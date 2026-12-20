#import "Power.h"
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <os/log.h>

// Require independent, affirmative battery readings. A missing source snapshot
// or a brief renegotiation of the power adapter must not put the Mac to sleep.
BOOL BatteryConfirmed(void) {
    CFTypeRef snap=IOPSCopyPowerSourcesInfo();
    if (!snap) return NO;
    CFStringRef source=IOPSGetProvidingPowerSourceType(snap);
    BOOL battery=source && CFEqual(source,CFSTR(kIOPSBatteryPowerValue));
    CFRelease(snap);
    if (!battery) return NO;
    io_service_t b=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"));
    if (!b) return NO;
    id ext=CFBridgingRelease(IORegistryEntryCreateCFProperty(b,CFSTR("ExternalConnected"),NULL,0));
    IOObjectRelease(b);
    return [ext isKindOfClass:NSNumber.class] && ![ext boolValue];
}

BOOL RequestClosedLidSleep(void) {
    io_connect_t root=IOPMFindPowerManagement(MACH_PORT_NULL);
    if (!root) return NO;
    NSNumber *disabled=PowerFlag(@"SleepDisabled");
    BOOL safe=disabled && !disabled.boolValue && BatteryConfirmed() && PowerFlag(@"AppleClamshellState").boolValue;
    IOReturn status=safe ? IOPMSleepSystem(root) : kIOReturnAborted;
    IOServiceClose(root);
    os_log(OS_LOG_DEFAULT, "LidScreen closed-lid sleep request 0x%x",status);
    return status==kIOReturnSuccess;
}

SMAppService *PowerService(void) {
    return [SMAppService daemonServiceWithPlistName:LS_AGENT_PLIST];
}
BOOL SetLogin(BOOL enabled, NSError **error) {
    SMAppService *login = SMAppService.mainAppService;
    if (enabled) return login.status==SMAppServiceStatusEnabled || [login registerAndReturnError:error];
    return login.status==SMAppServiceStatusNotRegistered || [login unregisterAndReturnError:error];
}
static xpc_connection_t connection(dispatch_queue_t queue) {
    xpc_connection_t c=xpc_connection_create_mach_service(LS_SERVICE,queue,XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
    if (c && RequirePeer(c,LS_HELPER_PATH)) return c;
    if (c) { xpc_connection_set_event_handler(c,^(xpc_object_t e){}); xpc_connection_resume(c); xpc_connection_cancel(c); }
    return nil;
}
static xpc_object_t request(PowerRequest op) {
    xpc_object_t m=xpc_dictionary_create(NULL,NULL,0);
    xpc_dictionary_set_int64(m,"operation",op);
    return m;
}
static PowerReply result(xpc_object_t msg) {
    return xpc_get_type(msg)==XPC_TYPE_DICTIONARY ? xpc_dictionary_get_int64(msg,"result") : Refused;
}
static const char *describe(SMAppServiceStatus s) {
    switch(s) {
        case SMAppServiceStatusNotRegistered: return "unregistered";
        case SMAppServiceStatusEnabled: return "enabled";
        case SMAppServiceStatusRequiresApproval: return "needs approval";
        case SMAppServiceStatusNotFound: return "not found";
    }
    return "unknown";
}
static int probe(void) {
    dispatch_queue_t q=dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
    xpc_connection_t c=connection(q);
    if (!c) { fprintf(stderr,"Helper identity check unavailable\n"); return 5; }
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block BOOL ok=NO;
    xpc_connection_set_event_handler(c,^(xpc_object_t event){});
    xpc_connection_resume(c);
    xpc_connection_send_message_with_reply(c,request(CheckService),q,^(xpc_object_t event) {
        ok=result(event)==Available;
        if (!ok && xpc_get_type(event)==XPC_TYPE_ERROR) {
            fprintf(stderr,"Helper: %s\n",xpc_dictionary_get_string(event,XPC_ERROR_KEY_DESCRIPTION));
        }
        dispatch_semaphore_signal(sem);
    });
    BOOL timeout=dispatch_semaphore_wait(sem,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC))!=0;
    xpc_connection_cancel(c);
    printf("Helper communication: %s\n",timeout?"timeout":(ok?"ready":"failed"));
    return !timeout && ok ? 0:6;
}
int ServiceCommand(NSString *option) {
    NSError *error=nil;
    BOOL ok=YES;
    SMAppService *daemon=PowerService();
    if ([option isEqual:@"--setup"]) {
        if (![NSBundle.mainBundle.bundlePath isEqualToString:LS_APP_PATH]) {
            fprintf(stderr,"Install at /Applications/LidScreen.app first.\n"); return 4;
        }
        if (daemon.status!=SMAppServiceStatusEnabled && daemon.status!=SMAppServiceStatusRequiresApproval)
            ok=[daemon registerAndReturnError:&error];
        if (ok) ok=SetLogin(YES,&error);
    } else if ([option isEqual:@"--login-on"]) ok=SetLogin(YES,&error);
    else if ([option isEqual:@"--login-off"]) ok=SetLogin(NO,&error);
    else if ([option isEqual:@"--unregister"]) {
        ok=SetLogin(NO,&error);
        if (ok && daemon.status!=SMAppServiceStatusNotRegistered) ok=[daemon unregisterAndReturnError:&error];
    } else if (![option isEqual:@"--status"] && ![option isEqual:@"--probe"]) return 64;
    if (error) fprintf(stderr,"%s\n",error.description.UTF8String);
    printf("Login: %s; power: %s\n",describe(SMAppService.mainAppService.status),describe(daemon.status));
    return [option isEqual:@"--probe"] ? probe() : (ok?0:1);
}

@implementation SessionPower {
    xpc_connection_t _channel;
    IOPMAssertionID _displayHold, _idleHold, _wakeHold;
    BOOL _failed, _ready, _ending, _restored, _restoring;
    NSTimeInterval _lastSent, _lastOK;
}
- (void)wakeForCharger {
    if (!_managed || _ending || _failed || !ExternalPower() || !PowerFlag(@"AppleClamshellState").boolValue) return;
    IOReturn status=IOPMAssertionDeclareUserActivity(CFSTR("LidScreen charger connected"),
                                                    kIOPMUserActiveLocal,&_wakeHold);
    os_log(OS_LOG_DEFAULT,"LidScreen AC display wake request 0x%x",status);
}
- (void)releaseHolds {
    if (_wakeHold) IOPMAssertionRelease(_wakeHold);
    _wakeHold=0;
    if (_displayHold) IOPMAssertionRelease(_displayHold);
    if (_idleHold) IOPMAssertionRelease(_idleHold);
    _displayHold = _idleHold = 0;
}
- (void)disconnect {
    if (_channel) xpc_connection_cancel(_channel);
    _channel=nil;
}
- (void)send:(PowerRequest)op {
    _lastSent=NSProcessInfo.processInfo.systemUptime;
    __weak SessionPower *weakSelf=self;
    xpc_connection_send_message_with_reply(_channel, request(op), dispatch_get_main_queue(), ^(xpc_object_t reply) {
        SessionPower *p=weakSelf;
        if (!p || !p->_channel) return;
        PowerReply state=result(reply);
        if (op==EndSession) {
            p->_restored = state==Released;
            p->_restoring=NO;
            [p disconnect];
        } else if (!p->_ending) {
            if (state==EnabledHere || state==AlreadyEnabled) {
                p->_ready=YES;
                p->_preexisting=state==AlreadyEnabled;
                p->_lastOK=NSProcessInfo.processInfo.systemUptime;
            } else p->_failed=YES;
        }
    });
}
- (BOOL)begin:(BOOL)closedMode {
    if (closedMode && !ExternalPower()) return NO;
    if (IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep,kIOPMAssertionLevelOn,
            CFSTR("LidScreen display"),&_displayHold)!=kIOReturnSuccess ||
        IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,kIOPMAssertionLevelOn,
            CFSTR("LidScreen session"),&_idleHold)!=kIOReturnSuccess) {
        [self releaseHolds]; return NO;
    }
    if (!closedMode) { _ready=YES; return YES; }
    _channel=connection(dispatch_get_main_queue());
    if (!_channel) { [self releaseHolds]; return NO; }
    _managed=YES;
    __weak SessionPower *weakSelf=self;
    xpc_connection_set_event_handler(_channel,^(xpc_object_t e){
        SessionPower *p=weakSelf;
        if (p && xpc_get_type(e)==XPC_TYPE_ERROR) { p->_failed=YES; p->_restoring=NO; }
    });
    xpc_connection_resume(_channel);
    [self send:BeginSession];
    return YES;
}
- (BOOL)alive {
    if (_failed || _ending) return NO;
    if (_channel && _ready) {
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        if (now-_lastOK>15) return NO;
        if (now-_lastSent>=4) [self send:PingSession];
    }
    return YES;
}
- (BOOL)restored {
    if (!_managed || _preexisting || _restored) return YES;
    NSNumber *flag=PowerFlag(@"SleepDisabled");
    return flag && !flag.boolValue;
}
- (void)stop {
    if (_ending) return;
    _ending=YES;
    [self releaseHolds];
    if (_channel) {
        _restoring=YES;
        [self send:EndSession];
    }
}
- (void)dealloc { [self releaseHolds]; [self disconnect]; }
@end
