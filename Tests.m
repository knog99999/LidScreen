#import "Automation.h"
#include <assert.h>
int main(void) {
    StartPolicy p={.reconnect=YES,.onAC=YES};
    WatchPower(&p,NO,1);
    assert(!p.onAC && !p.pending);
    WatchPower(&p,YES,12);
    assert(!TakeStart(&p,NO,YES,12) && !TakeStart(&p,YES,NO,12));
    assert(TakeStart(&p,YES,YES,12));
    WatchPower(&p,YES,13);
    assert(!TakeStart(&p,YES,YES,13));
    SetPause(&p,YES);
    WatchPower(&p,NO,14); WatchPower(&p,YES,15);
    assert(!p.pending);
    SetPause(&p,NO);
    p.reconnect=NO;
    WatchPower(&p,NO,16); WatchPower(&p,YES,17);
    assert(!p.pending);
    puts("PASS: immediate AC edge, no duplicate starts, manual pause, opt-out, service readiness");
    for (unsigned mask=0;mask<16;mask++) {
        SleepPlan plan=OnRemoval(!!(mask&1),!!(mask&2),!!(mask&4),!!(mask&8),12);
        assert(plan.armed==(mask==3));
    }
    for (unsigned mask=0;mask<64;mask++) {
        SleepPlan plan=OnRemoval(YES,YES,NO,NO,100);
        BOOL ok=TakeSleep(&plan,101,!!(mask&1),!!(mask&2),!!(mask&4),!!(mask&8),!!(mask&16),!!(mask&32));
        assert(ok==(mask==61));
    }
    SleepPlan plan=OnRemoval(YES,YES,NO,NO,50);
    assert(!TakeSleep(&plan,50.3,YES,NO,YES,YES,YES,YES));
    assert(!TakeSleep(&plan,51,YES,NO,NO,YES,YES,YES));
    assert(!TakeSleep(&plan,51,YES,NO,YES,YES,YES,NO));
    assert(TakeSleep(&plan,51,YES,NO,YES,YES,YES,YES));
    assert(!TakeSleep(&plan,52,YES,NO,YES,YES,YES,YES));
    plan=OnRemoval(YES,YES,NO,NO,55);
    assert(!TakeSleep(&plan,56,NO,NO,YES,YES,YES,YES) && !plan.armed);
    plan=OnRemoval(YES,YES,NO,NO,60);
    assert(!TakeSleep(&plan,60.2,YES,YES,YES,YES,YES,YES) && !plan.armed);
    plan=OnRemoval(YES,YES,NO,NO,65);
    assert(!TakeSleep(&plan,90,YES,NO,YES,YES,YES,YES) && !plan.armed);
    puts("PASS: sleep guards, unplug debounce, prompt release, AC bounce, lid opens, stale request, one shot");
    ScreenRecovery r={0};
    assert(NextRepair(&r,0,YES,YES)==WaitForScreen);
    assert(NextRepair(&r,2,NO,YES)==WakeScreen);
    assert(NextRepair(&r,2.5,NO,YES)==WaitForScreen);
    assert(NextRepair(&r,4,NO,YES)==WakeScreen);
    assert(NextRepair(&r,7,NO,YES)==WakeScreen);
    assert(NextRepair(&r,10,NO,YES)==RebuildScreen);
    assert(NextRepair(&r,13,NO,YES)==WakeScreen);
    assert(NextRepair(&r,20,NO,YES)==RebuildScreen);
    assert(NextRepair(&r,23,NO,YES)==WakeScreen);
    assert(NextRepair(&r,25,NO,YES)==WaitForScreen);
    assert(NextRepair(&r,34,NO,YES)==EndRecovery);
    assert(NextRepair(&r,35,YES,YES)==WaitForScreen && !r.active && r.rebuilds==0);
    assert(NextRepair(&r,36,NO,NO)==ResetMode);
    puts("PASS: short notification wake, bounded repairs, two rebuilds, timeout, reset on success");
    return 0;
}
