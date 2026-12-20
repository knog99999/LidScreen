#import <Cocoa/Cocoa.h>
#import <CoreServices/CoreServices.h>
#import "Screen.h"
#import "Power.h"
#import "Automation.h"
#import <IOKit/ps/IOPowerSources.h>
#import <os/log.h>
#import <time.h>

static double ContinuousSeconds(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)/1e9; }
static BOOL Closed(void) { return PowerFlag(@"AppleClamshellState").boolValue; }
static void powerChanged(void *context) {
    [(__bridge id)context performSelectorOnMainThread:@selector(powerEvent:) withObject:nil waitUntilDone:NO];
}

static void LaunchParsecIfNeeded(void) {
    NSString *identifier=@"tv.parsec.www";
    if ([NSRunningApplication runningApplicationsWithBundleIdentifier:identifier].count) return;
    NSURL *url=[NSURL fileURLWithPath:@"/Applications/Parsec.app" isDirectory:YES];
    if (![[NSBundle bundleWithURL:url].bundleIdentifier isEqual:identifier]) return;
    NSWorkspaceOpenConfiguration *config=NSWorkspaceOpenConfiguration.configuration;
    config.activates=NO;
    config.hides=YES;
    config.createsNewApplicationInstance=NO;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            os_log(OS_LOG_DEFAULT,"LidScreen Parsec launch success=%d",app!=nil && !error);
        }];
}


typedef NS_ENUM(int, Phase) { Idle, Connecting, OpeningService, Streaming, Stopping };
static const CGFloat W = 450, H = 330;
static NSString * const Undo = @"sudo pmset disablesleep 0";

static NSTextField *Label(NSView *view, NSRect frame, NSString *text, CGFloat size, BOOL bold) {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size weight:bold ? NSFontWeightSemibold : NSFontWeightRegular];
    label.textColor = bold ? NSColor.labelColor : NSColor.secondaryLabelColor;
    [view addSubview:label];
    return label;
}
static NSButton *Button(NSView *view, NSRect frame, NSString *title, id target, SEL action) {
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeLarge;
    button.frame = frame;
    [view addSubview:button];
    return button;
}
// An agent application has no Dock tile or visible application menu.
@interface LidPanel : NSWindow
@end
@implementation LidPanel
- (void)miniaturize:(id)sender { [self performClose:sender]; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagCommand |
        NSEventModifierFlagControl | NSEventModifierFlagShift | NSEventModifierFlagOption);
    if (flags == NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"q"] || [key isEqual:@"h"]) {
            [NSApp sendAction:@selector(hidePanel:) to:NSApp.delegate from:self];
            return YES;
        }
        if ([key isEqual:@"w"] || [key isEqual:@"m"]) {
            [self performClose:self];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}
@end

static NSWindow *Window(NSSize size, NSString *title) {
    NSWindow *win = [[LidPanel alloc] initWithContentRect:(NSRect){.size=size}
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    win.title = title;
    win.releasedWhenClosed = NO;
    win.restorable = NO;
    return win;
}

@interface LidScreenApp : NSObject <NSApplicationDelegate, NSWindowDelegate>
@end
@implementation LidScreenApp {
    NSWindow *_win, *_welcome;
    NSTextField *_status, *_detail, *_hint, *_powerNote, *_footer;
    NSStatusItem *_tray;
    NSMenuItem *_trayState, *_trayStop, *_loginItem, *_connectItem, *_approval, *_pauseItem;
    StartPolicy _policy;
    BOOL _automatic, _resumeFromAC, _openParsec, _retryOnOpen;
    NSMenuItem *_parsecItem;
    SleepPlan _sleep;
    ScreenRecovery _repair;
    NSTimeInterval _wakeUntil, _healthySince;
    BOOL _screenSleepRetried;
    BOOL _sleepFailed;
    CFRunLoopSourceRef _powerSource;
    NSTimeInterval _checkServices;
    BOOL _approved;
    NSUInteger _retries;
    NSButton *_closed, *_action;
    NSSegmentedControl *_mode;
    RemoteScreen *_screen;
    SessionPower *_power;
    Phase _phase;
    NSTimeInterval _since;
    BOOL _switched, _quitting;
    NSString *_message;
    NSTimer *_timer;
}
- (BOOL)lidMode { return _closed.state == NSControlStateValueOn; }
- (BOOL)retina { return _mode.selectedSegment == 0; }
- (void)setPhase:(Phase)phase {
    _phase = phase;
    _since = NSProcessInfo.processInfo.systemUptime;
    _closed.enabled = _mode.enabled = phase == Idle;
    _action.enabled = phase == Idle || phase == Streaming;
    _action.title = phase == Idle ? @"시작" : (phase == Streaming ? @"일시 중지" : @"준비 중");
    if (phase == Stopping) _action.title = @"복원 중";
    _action.keyEquivalent = phase == Idle ? @"\r" : @"";
    [self syncItems];
    _footer.stringValue = phase == Streaming ? @"창을 닫아도 가상 화면은 유지됩니다." :
        @"Parsec  ›  Settings  ›  Host  ›  Display";
}
- (void)showStatus:(NSString *)status detail:(NSString *)detail color:(NSColor *)color {
    if (![_trayState.title isEqualToString:status]) {
        _trayState.title = status;
        _tray.button.toolTip = [@"LidScreen  ·  " stringByAppendingString:status];
    }
    _status.stringValue = status;
    _status.textColor = color;
    _detail.stringValue = detail;
}
- (void)optionsChanged:(id)sender {
    _hint.stringValue = self.retina ? @"3840 × 2160 픽셀로 렌더링합니다. Parsec에서 4K로 표시될 수 있어요."
                                  : @"1920 × 1080 픽셀로 렌더링해 전송 부하를 줄입니다.";
    _powerNote.stringValue = self.lidMode ?
        @"덮개를 닫은 채 전원을 빼면 잠자기를 요청합니다.\n다시 연결하면 가상 화면을 복구합니다." :
        @"가상 화면만 켭니다. 덮개를 닫으면 Mac이 잠들 수 있습니다.";
}
- (void)syncItems {
    _trayStop.hidden = _phase!=Streaming;
    _pauseItem.hidden = _phase!=Idle;
    _pauseItem.title = _policy.paused ? @"다시 시작" : (_policy.onAC ? @"가상 화면 시작" : @"자동 시작 일시 중지");
    _connectItem.state = _policy.reconnect ? NSControlStateValueOn : NSControlStateValueOff;
    _approval.hidden = _approved;
    _parsecItem.state = _openParsec ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)readServices {
    _approved = PowerService().status==SMAppServiceStatusEnabled;
    _loginItem.state = SMAppService.mainAppService.status==SMAppServiceStatusEnabled ?
        NSControlStateValueOn : NSControlStateValueOff;
    _checkServices=NSProcessInfo.processInfo.systemUptime+4;
    [self syncItems];
}
- (void)idle:(NSString *)message {
    [self setPhase:Idle];
    _message=message;
    [self optionsChanged:nil];
    [self refreshIdle];
}
- (void)refreshIdle {
    _action.enabled = !self.lidMode || (_policy.onAC && _approved);
    _action.title = _policy.paused ? @"다시 시작" : @"시작";
    if (_policy.paused)
        [self showStatus:@"일시 중지됨" detail:@"직접 다시 시작할 때까지 자동으로 켜지지 않습니다." color:NSColor.labelColor];
    else if (self.lidMode && !_approved)
        [self showStatus:@"전원 서비스 승인 필요" detail:@"메뉴 막대에서 ‘전원 서비스 설정’을 선택하세요." color:NSColor.systemOrangeColor];
    else if (_sleepFailed && !_policy.onAC)
        [self showStatus:@"잠자기 요청 실패" detail:@"가방에 넣기 전에 잠자기를 확인하세요." color:NSColor.systemOrangeColor];
    else if (self.lidMode && !_policy.onAC)
        [self showStatus:@"전원 연결 대기 중" detail:_policy.reconnect ? @"전원이 연결되면 자동으로 시작합니다." : @"충전기를 연결하고 시작을 누르세요." color:NSColor.labelColor];
    else [self showStatus:@"가상 화면 대기 중" detail:_message ?: @"시작 후 Parsec에서 LidScreen을 선택하세요." color:NSColor.labelColor];
}
- (void)loginToggle:(id)sender {
    NSError *error=nil;
    if (!SetLogin(SMAppService.mainAppService.status!=SMAppServiceStatusEnabled,&error)) {
        NSAlert *alert=[NSAlert new];
        alert.messageText=@"로그인 시 자동 실행 설정을 확인하세요";
        alert.informativeText=error.localizedDescription ?: @"시스템 설정의 로그인 항목을 확인하세요.";
        [alert runModal];
    }
    [self readServices];
}
- (void)connectToggle:(id)sender {
    _policy.reconnect=!_policy.reconnect;
    if (!_policy.reconnect) { _policy.pending=_resumeFromAC=_retryOnOpen=NO; _wakeUntil=0; }
    [NSUserDefaults.standardUserDefaults setBool:_policy.reconnect forKey:@"StartOnAC"];
    [self syncItems];
}
- (void)parsecToggle:(id)sender {
    _openParsec=!_openParsec;
    [NSUserDefaults.standardUserDefaults setBool:_openParsec forKey:@"OpenParsecOnAC"];
    [self syncItems];
}
- (void)openServiceSettings:(id)sender {
    NSError *error=nil;
    if (PowerService().status==SMAppServiceStatusNotRegistered &&
        ![PowerService() registerAndReturnError:&error]) {
        NSAlert *a=[NSAlert alertWithError:error];
        [a runModal];
        return;
    }
    [SMAppService openSystemSettingsLoginItems];
}
- (void)pauseUser:(BOOL)pause {
    SetPause(&_policy,pause);
    _resumeFromAC=_retryOnOpen=_sleep.armed=NO;
    [NSUserDefaults.standardUserDefaults setBool:pause forKey:@"UserPaused"];
    [self syncItems];
}
- (void)startFromMenu:(id)sender {
    if (_phase!=Idle) return;
    if (!_policy.onAC && self.lidMode) { [self pauseUser:!_policy.paused]; return; }
    if (!_approved && self.lidMode) { [self openServiceSettings:nil]; return; }
    [self toggle:sender];
}
- (void)showPanel:(id)sender {
    if (NSApp.hidden) [NSApp unhide:nil];
    if (_win.miniaturized) [_win deminiaturize:nil];
    for (NSScreen *screen in NSScreen.screens) {
        NSRect r = screen.visibleFrame;
        if (!NSPointInRect(NSEvent.mouseLocation, screen.frame)) continue;
        if (screen != _win.screen) {
            [_win setFrameOrigin:NSMakePoint(round(NSMidX(r)-NSWidth(_win.frame)/2),
                                             round(NSMidY(r)-NSHeight(_win.frame)/2))];
        }
        break;
    }
    [_win makeKeyAndOrderFront:nil];
    [NSApp activate];
}
- (void)hidePanel:(id)sender {
    [_welcome orderOut:nil];
    [_win orderOut:nil];
    if (NSApp.active) [NSApp hide:nil];
}
- (void)stopFromMenu:(id)sender {
    if (_phase == Streaming) [self toggle:sender];
}
- (void)quitCompletely:(id)sender {
    _quitting = YES;
    [NSApp terminate:sender];
}
- (void)installMenus {
    NSMenu *bar = [NSMenu new];
    NSMenuItem *item = [bar addItemWithTitle:@"LidScreen" action:nil keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"LidScreen"];
    [menu addItemWithTitle:@"창 닫기" action:@selector(performClose:) keyEquivalent:@"w"];
    [menu addItemWithTitle:@"LidScreen 숨기기" action:@selector(hidePanel:) keyEquivalent:@"q"].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"LidScreen 완전히 종료" action:@selector(quitCompletely:) keyEquivalent:@""].target = self;
    item.submenu = menu;
    NSApp.mainMenu = bar;
    _tray = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"display.2" accessibilityDescription:@"LidScreen"];
    if (symbol) _tray.button.image = symbol;
    else _tray.button.title = @"LS";
    NSMenu *trayMenu = [NSMenu new];
    _trayState = [trayMenu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    [trayMenu addItem:NSMenuItem.separatorItem];
    [trayMenu addItemWithTitle:@"LidScreen 열기" action:@selector(showPanel:) keyEquivalent:@""].target = self;
    _approval=[trayMenu addItemWithTitle:@"전원 서비스 설정…" action:@selector(openServiceSettings:) keyEquivalent:@""];
    _approval.target=self;
    [trayMenu addItem:NSMenuItem.separatorItem];
    _loginItem=[trayMenu addItemWithTitle:@"로그인 시 자동 실행" action:@selector(loginToggle:) keyEquivalent:@""];
    _loginItem.target=self;
    _connectItem=[trayMenu addItemWithTitle:@"전원 연결 시 자동 시작" action:@selector(connectToggle:) keyEquivalent:@""];
    _connectItem.target=self;
    _parsecItem=[trayMenu addItemWithTitle:@"전원 재연결 시 Parsec도 실행" action:@selector(parsecToggle:) keyEquivalent:@""];
    _parsecItem.target=self;
    NSMenuItem *autoStop=[trayMenu addItemWithTitle:@"전원 분리 시 자동 중지" action:nil keyEquivalent:@""];
    autoStop.state=NSControlStateValueOn;
    [trayMenu addItem:NSMenuItem.separatorItem];
    _pauseItem=[trayMenu addItemWithTitle:@"다시 시작" action:@selector(startFromMenu:) keyEquivalent:@""];
    _pauseItem.target=self;
    _trayStop = [trayMenu addItemWithTitle:@"일시 중지" action:@selector(stopFromMenu:) keyEquivalent:@""];
    _trayStop.target = self;
    [trayMenu addItem:NSMenuItem.separatorItem];
    [trayMenu addItemWithTitle:@"LidScreen 완전히 종료" action:@selector(quitCompletely:) keyEquivalent:@""].target = self;
    _tray.menu = trayMenu;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs registerDefaults:@{@"StartOnAC":@YES,@"UserPaused":@NO,@"OpenParsecOnAC":@YES}];
    _policy.paused=[prefs boolForKey:@"UserPaused"];
    _policy.reconnect=[prefs boolForKey:@"StartOnAC"];
    _openParsec=[prefs boolForKey:@"OpenParsecOnAC"];
    _policy.onAC=ExternalPower();
    [self installMenus];
    [self readServices];
    BOOL login=_loginItem.state==NSControlStateValueOn;
    _policy.pending=login && _policy.onAC && !_policy.paused;
    _policy.earliest=NSProcessInfo.processInfo.systemUptime+1.5;
    _win = Window(NSMakeSize(W,H), @"LidScreen 1.3");
    _win.delegate = self;
    NSView *v = _win.contentView;
    NSImageView *icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"display.2" accessibilityDescription:@"가상 디스플레이"]];
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:34 weight:NSFontWeightMedium];
    icon.contentTintColor = NSColor.controlAccentColor;
    icon.frame = NSMakeRect(23,258,51,48);
    [v addSubview:icon];
    _status = Label(v,NSMakeRect(86,282,347,27),@"",19,YES);
    _detail = Label(v,NSMakeRect(86,242,346,37),@"",12,NO);
    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(24,233,W-48,1)];
    line.boxType = NSBoxSeparator;
    [v addSubview:line];
    Label(v,NSMakeRect(24,200,402,22),@"1920 × 1080   ·   60 Hz",15,YES);
    _mode = [NSSegmentedControl segmentedControlWithLabels:@[@"HiDPI  (2×)", @"표준  (1×)"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(optionsChanged:)];
    _mode.controlSize = NSControlSizeLarge;
    _mode.segmentDistribution = NSSegmentDistributionFillEqually;
    _mode.frame = NSMakeRect(21,161,408,34);
    _mode.selectedSegment = 0;
    [v addSubview:_mode];
    _hint = Label(v,NSMakeRect(24,123,405,33),@"",12,NO);
    _closed = [NSButton checkboxWithTitle:@"덮개를 닫아도 잠자기 방지" target:self action:@selector(options:)];
    _closed.frame = NSMakeRect(22,103,402,23);
    _closed.state = NSControlStateValueOn;
    [v addSubview:_closed];
    _powerNote = Label(v,NSMakeRect(43,56,390,44),@"",12,NO);
    _action = Button(v,NSMakeRect(306,13,125,36),@"시작",self,@selector(toggle:));
    _footer = Label(v,NSMakeRect(24,18,275,21),@"",12,NO);
    [self idle:nil];
    [_win center];
    if (!login) [self showPanel:nil];
    _powerSource=IOPSNotificationCreateRunLoopSource(powerChanged,(__bridge void *)self);
    if (_powerSource) CFRunLoopAddSource(CFRunLoopGetMain(),_powerSource,kCFRunLoopCommonModes);
    NSNotificationCenter *nc=NSWorkspace.sharedWorkspace.notificationCenter;
    [nc addObserver:self selector:@selector(powerEvent:) name:NSWorkspaceDidWakeNotification object:nil];
    [nc addObserver:self selector:@selector(powerEvent:) name:NSWorkspaceScreensDidSleepNotification object:nil];
    _timer = [NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSModalPanelRunLoopMode];
}
- (void)dealloc {
    if (_powerSource) { CFRunLoopSourceInvalidate(_powerSource); CFRelease(_powerSource); }
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
}
- (void)powerEvent:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self tick:nil];
        if ([note.name isEqual:NSWorkspaceScreensDidSleepNotification] &&
            self->_wakeUntil>ContinuousSeconds() && self->_policy.onAC && !self->_policy.paused &&
            !self->_screenSleepRetried) {
            self->_screenSleepRetried=YES;
            [self->_power wakeForCharger];
        }
    });
}
- (void)options:(id)sender { [self optionsChanged:nil]; [self refreshIdle]; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    [self showPanel:nil]; return NO;
}
- (void)showWelcome {
    for (NSScreen *s in NSScreen.screens) {
        if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] != _screen.displayID) continue;
        _welcome = Window(NSMakeSize(378,158), @"LidScreen");
        NSView *v = _welcome.contentView;
        Label(v,NSMakeRect(22,106,336,29),@"가상 화면에 연결됐습니다",19,YES);
        Label(v,NSMakeRect(22,53,336,50),
              self.retina ? @"1920 × 1080 HiDPI  ·  60 Hz\n이 창을 닫아도 화면은 유지됩니다." :
                            @"1920 × 1080 표준  ·  60 Hz\n이 창을 닫아도 화면은 유지됩니다.",13,NO);
        Button(v,NSMakeRect(254,12,108,36),@"확인",_welcome,@selector(performClose:));
        NSRect r = s.visibleFrame;
        [_welcome setFrameOrigin:NSMakePoint(NSMidX(r)-189,NSMidY(r)-90)];
        [_welcome orderFront:nil];
        return;
    }
}
- (void)toggle:(id)sender {
    if (_phase == Streaming) { [self pauseUser:YES]; [self stop:nil]; return; }
    if (_phase != Idle || (self.lidMode && !ExternalPower())) return;
    _automatic = sender==nil;
    if (!_automatic) [self pauseUser:NO];
    _policy.pending=NO;
    _switched=NO;
    _repair=(ScreenRecovery){0};
    _power=[SessionPower new];
    if (![_power begin:self.lidMode]) {
        [self retryIfNeeded];
        [self stop:@"전원 서비스를 확인하지 못했습니다."];
        return;
    }
    if (self.lidMode && _resumeFromAC && Closed()) {
        _screenSleepRetried=NO;
        _wakeUntil=ContinuousSeconds()+40;
        [_power wakeForCharger];
    }
    [self setPhase:OpeningService];
    [self showStatus:@"원격 화면 준비 중" detail:@"전원 서비스에 연결하고 있습니다." color:NSColor.labelColor];
}
- (void)retryIfNeeded {
    if (_automatic && _policy.onAC && !_policy.paused && _retries<3) {
        _policy.pending=YES;
        _policy.earliest=NSProcessInfo.processInfo.systemUptime+2*(++_retries);
    }
}
- (void)replaceScreen {
    if (_switched) ArrangePair(_screen.displayID,NO);
    _switched=NO;
    [_screen disconnect];
    _screen=[[RemoteScreen alloc] initWithRetina:self.retina];
    os_log(OS_LOG_DEFAULT,"LidScreen display id=%u rebuilds=%u",_screen.displayID,_repair.rebuilds);
}
- (void)startStreaming {
    [self setPhase:Streaming];
    _healthySince=ContinuousSeconds();
    if (!_automatic && _win.visible && !NSApp.hidden) [self showWelcome];
    if (_power.preexisting)
        _powerNote.stringValue = @"실행 전부터 시스템 잠자기가 꺼져 있습니다.\n중지해도 기존 설정을 그대로 유지합니다.";
    else if (self.lidMode)
        _powerNote.stringValue = @"덮개가 닫혀 있을 때 전원을 빼면 잠자기를 요청합니다.\nParsec의 호스트 화면으로 LidScreen을 선택하세요.";
}
- (void)refreshStreaming {
    double now=ContinuousSeconds();
    BOOL closed=self.lidMode && Closed();
    BOOL ready=_screen.ready;
    RepairAction repair=NextRepair(&_repair,now,ready,closed && now<_wakeUntil);
    if (!ready) {
        _healthySince=0;
        if (repair==EndRecovery) {
            _retryOnOpen=closed && _policy.reconnect && _automatic;
            [self stop:@"가상 화면을 복구하지 못했습니다. 덮개를 열어 주세요."];
            return;
        }
        if (repair==WakeScreen || repair==RebuildScreen) {
            if (closed && now<_wakeUntil) [_power wakeForCharger];
        }
        if (repair==RebuildScreen) [self replaceScreen];
        else if (_screen && (repair==ResetMode || repair==WakeScreen)) [_screen selectRequestedMode];
        [self showStatus:@"가상 화면 복구 중" detail:@"디스플레이가 준비되면 자동으로 연결합니다." color:NSColor.systemOrangeColor];
        return;
    }
    if (_phase==Connecting) [self startStreaming];
    if (!_healthySince) _healthySince=now;
    if (self.lidMode) {
        if (closed && !_switched && CGMainDisplayID()!=_screen.displayID)
            _switched=ArrangePair(_screen.displayID,YES);
        if (!closed && _switched) {
            if (CGMainDisplayID()!=_screen.displayID || ArrangePair(_screen.displayID,NO)) _switched=NO;
        }
    }
    if (now-_healthySince>=1.0 && _resumeFromAC) {
        _resumeFromAC=NO;
        if (_openParsec && _policy.reconnect && _automatic && ExternalPower()) LaunchParsecIfNeeded();
    }
    if (now-_healthySince>=12) _retries=0;
    [self showStatus:self.lidMode ? @"LidScreen 사용 중" : @"가상 화면만 사용 중"
              detail:_screen.modeDescription color:NSColor.systemGreenColor];
}
- (void)checkSleep {
    if (!_sleep.armed) return;
    NSNumber *disabled=PowerFlag(@"SleepDisabled");
    if (TakeSleep(&_sleep,ContinuousSeconds(),Closed(),_policy.onAC,_phase==Idle,
                 self.lidMode && !_quitting && !_policy.paused,BatteryConfirmed(),disabled && !disabled.boolValue)) {
        _sleepFailed=!RequestClosedLidSleep();
    }
}
- (void)tick:(NSTimer *)timer {
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    NSTimeInterval elapsed=now-_since;
    BOOL prev=_policy.onAC;
    WatchPower(&_policy,ExternalPower(),now);
    if (prev!=_policy.onAC) {
        _retries=0;
        _retryOnOpen=NO;
        _resumeFromAC=_policy.pending;
        _sleepFailed=NO;
        _sleep=(SleepPlan){0};
        if (!_policy.onAC) {
            BOOL managed=self.lidMode && _power.managed && _phase!=Idle && _phase!=Stopping;
            _sleep=OnRemoval(managed,Closed(),_policy.paused || _quitting,_power.preexisting,ContinuousSeconds());
        }
        os_log(OS_LOG_DEFAULT,"LidScreen AC=%d sleepPending=%d resume=%d",_policy.onAC,_sleep.armed,_resumeFromAC);
        [self syncItems];
    }
    if (_phase!=Idle && _phase!=Stopping && !_policy.onAC && (self.lidMode || _automatic || prev)) {
        [self stop:@"전원이 분리되어 중지했습니다."];
        return;
    }
    if (_phase==Stopping) {
        if (_sleep.armed && !Closed()) _sleep.armed=NO;
        if (!_power.restoring || elapsed>7) [self finishStop];
        return;
    }
    if (_quitting) return;
    if (_phase==Idle) {
        if (_retryOnOpen && _policy.onAC && _policy.reconnect && !_policy.paused && !Closed()) {
            _retryOnOpen=NO;
            _policy.pending=YES;
            _policy.earliest=now;
        }
        if (TakeStart(&_policy,YES,_approved || !self.lidMode,now)) { [self toggle:nil]; return; }
        if (now>=_checkServices) [self readServices];
        [self refreshIdle];
        [self checkSleep];
        return;
    }
    if (!_power.alive) {
        if (_phase==OpeningService || _resumeFromAC) [self retryIfNeeded];
        [self stop:@"전원 서비스가 연결되지 않아 중지했습니다."];
        return;
    }
    if (_phase==OpeningService) {
        if (_power.ready && (!self.lidMode || PowerFlag(@"SleepDisabled").boolValue)) {
            if (_wakeUntil>ContinuousSeconds()) [_power wakeForCharger];
            [self setPhase:Connecting];
            [self replaceScreen];
            [self refreshStreaming];
        } else if (elapsed>8) {
            [self retryIfNeeded]; [self stop:@"전원 서비스 응답이 없습니다."];
        }
        return;
    }
    if (self.lidMode && !PowerFlag(@"SleepDisabled").boolValue) {
        [self stop:@"잠자기 설정이 바뀌어 중지했습니다."]; return;
    }
    [self refreshStreaming];
    if (now>=_checkServices) [self readServices];
}
- (void)stop:(NSString *)message {
    if (_phase == Stopping) return;
    _message = message;
    _repair=(ScreenRecovery){0};
    _wakeUntil=0;
    [self setPhase:Stopping];
    [_welcome close];
    _welcome = nil;
    if (_switched) ArrangePair(_screen.displayID, NO);
    _switched = NO;
    [_screen disconnect];
    _screen = nil;
    [_power stop];
    [self showStatus:@"중지 중" detail:@"잠자기 설정을 확인하고 있습니다." color:NSColor.labelColor];
}
- (void)finishStop {
    BOOL warn = _power.managed && !_power.restored;
    _power = nil;
    [self idle:_message];
    if (warn) {
        _sleep.armed=NO;
        [self showPanel:nil];
        NSAlert *a = [NSAlert new];
        a.messageText = @"잠자기 복원을 확인하지 못했습니다";
        a.informativeText = [NSString stringWithFormat:@"가방에 넣기 전에 터미널에서 다음 명령을 실행하세요.\n\n%@",Undo];
        [a addButtonWithTitle:@"명령 복사"];
        [a addButtonWithTitle:@"닫기"];
        if ([a runModal] == NSAlertFirstButtonReturn) {
            [NSPasteboard.generalPasteboard clearContents];
            [NSPasteboard.generalPasteboard setString:Undo forType:NSPasteboardTypeString];
        }
    }
    if (_quitting) [NSApp replyToApplicationShouldTerminate:YES];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self tick:nil]; });
}
- (BOOL)windowShouldClose:(NSWindow *)sender { [self hidePanel:sender]; return NO; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return NO; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    // Keep the session for an ordinary quit request. Allow logout and shutdown.
    NSAppleEventDescriptor *event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    if (!_quitting && event.eventID == kAEQuitApplication &&
        ![event paramDescriptorForKeyword:kAEQuitReason]) {
        pid_t pid = [event attributeDescriptorForKeyword:keySenderPIDAttr].int32Value;
        NSString *source = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier;
        if (![source isEqualToString:@"com.apple.loginwindow"]) {
            [self hidePanel:nil];
            return NSTerminateCancel;
        }
    }
    if (_phase == Idle) return NSTerminateNow;
    _quitting = YES;
    [self stop:nil];
    return NSTerminateLater;
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc==2 && strncmp(argv[1],"--",2)==0) return ServiceCommand(@(argv[1]));
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) LidScreenApp *delegate = [LidScreenApp new];
        NSApp.delegate = delegate;
        [NSApp run];
        (void)delegate;
    }
    return 0;
}
