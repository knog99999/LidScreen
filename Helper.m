#import "Shared.h"
#import <sys/stat.h>
#import <sys/wait.h>
#import <spawn.h>
#import <unistd.h>
#import <fcntl.h>
#import <errno.h>
#import <signal.h>
#import <time.h>

// The privileged process has one fixed job. No caller-provided paths, commands or arguments.
static const char *marker = "/private/var/db/local.lidscreen.power.restore";
static xpc_connection_t owner;
static uint64_t lastPing;
static BOOL pendingRestore;
static dispatch_source_t clockSource, termination;
static xpc_connection_t listener;
static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)/NSEC_PER_SEC; }

static BOOL setSleepDisabled(BOOL disabled) {
    char *args[] = {"/usr/bin/pmset", "disablesleep", disabled ? "1" : "0", NULL};
    char *env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL=C", NULL};
    pid_t pid = 0;
    if (posix_spawn(&pid,args[0],NULL,NULL,args,env)) return NO;
    int status = 0;
    pid_t result;
    do { result = waitpid(pid,&status,0); } while (result<0 && errno==EINTR);
    if (result!=pid || !WIFEXITED(status) || WEXITSTATUS(status)) return NO;
    for (int i=0; i<10; ++i) {
        NSNumber *state = PowerFlag(@"SleepDisabled");
        if (state && state.boolValue==disabled) return YES;
        usleep(50000);
    }
    return NO;
}
static BOOL consoleUser(xpc_connection_t peer) {
    struct stat st;
    return stat("/dev/console",&st)==0 && st.st_uid>0 && st.st_uid==xpc_connection_get_euid(peer);
}
static BOOL restore(void) {
    owner = nil;
    if (!pendingRestore) return YES;
    NSNumber *disabled = PowerFlag(@"SleepDisabled");
    if ((!disabled || disabled.boolValue) && !setSleepDisabled(NO)) return NO;
    if (unlink(marker)!=0 && errno!=ENOENT) return NO;
    pendingRestore = NO;
    return YES;
}
static BOOL beginLease(void) {
    if (pendingRestore && !restore()) return NO;
    NSNumber *disabled = PowerFlag(@"SleepDisabled");
    if (!disabled) return NO;
    if (disabled.boolValue) return YES;
    // Record only changes we own, so a restart after an unclean shutdown can undo them.
    int fd = open(marker,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
    if (fd<0) return NO;
    close(fd);
    pendingRestore=YES;
    if (setSleepDisabled(YES)) return YES;
    restore();
    return NO;
}
static PowerReply handle(xpc_connection_t peer, PowerRequest op) {
    if (op==CheckService) return Available;
    if (op==EndSession) return peer==owner && restore() ? Released : Refused;
    if (op!=BeginSession && op!=PingSession) return Refused;
    if (!consoleUser(peer) || !ExternalPower()) {
        if (peer==owner) restore();
        return Refused;
    }
    if (owner && owner!=peer) return Refused;
    if (!owner) {
        if (op!=BeginSession || !beginLease()) return Refused;
        owner=peer;
    }
    lastPing=now();
    return pendingRestore ? EnabledHere : AlreadyEnabled;
}
static void acceptPeer(xpc_connection_t peer) {
    xpc_connection_set_target_queue(peer,dispatch_get_main_queue());
    xpc_connection_set_event_handler(peer,^(xpc_object_t event) {
        @autoreleasepool {
            if (xpc_get_type(event)==XPC_TYPE_ERROR) {
                if (peer==owner) restore();
                return;
            }
            if (xpc_get_type(event)!=XPC_TYPE_DICTIONARY) return;
            xpc_object_t reply=xpc_dictionary_create_reply(event);
            if (!reply) return;
            PowerReply state=handle(peer,xpc_dictionary_get_int64(event,"operation"));
            xpc_dictionary_set_int64(reply,"result",state);
            xpc_connection_send_message(peer,reply);
        }
    });
    xpc_connection_resume(peer);
}
int main(void) {
    @autoreleasepool {
        if (geteuid()!=0) return 1;
        struct stat st;
        if (lstat(marker,&st)==0 && st.st_uid==0 && S_ISREG(st.st_mode)) {
            pendingRestore=YES;
            restore();
        }
        listener=xpc_connection_create_mach_service(LS_SERVICE,dispatch_get_main_queue(),XPC_CONNECTION_MACH_SERVICE_LISTENER);
        if (!listener || !RequirePeer(listener,LS_APP_PATH)) return 2;
        xpc_connection_set_event_handler(listener,^(xpc_object_t e){
            if (xpc_get_type(e)==XPC_TYPE_CONNECTION) acceptPeer(e);
        });
        signal(SIGTERM,SIG_IGN);
        termination=dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL,SIGTERM,0,dispatch_get_main_queue());
        dispatch_source_set_event_handler(termination,^{ restore(); exit(0); });
        dispatch_resume(termination);
        clockSource=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
        dispatch_source_set_timer(clockSource,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),NSEC_PER_SEC,NSEC_PER_MSEC*150);
        dispatch_source_set_event_handler(clockSource,^{
            @autoreleasepool {
                if ((owner && (!ExternalPower() || !consoleUser(owner) || now()-lastPing>25)) ||
                    (!owner && pendingRestore)) restore();
            }
        });
        dispatch_resume(clockSource);
        xpc_connection_resume(listener);
    }
    dispatch_main();
}
