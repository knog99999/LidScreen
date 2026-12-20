#import <Foundation/Foundation.h>

// Manual pauses survive restarts. A power loss only ends this session.
typedef struct {
    BOOL paused, reconnect, onAC, pending;
    NSTimeInterval earliest;
} StartPolicy;
static inline void WatchPower(StartPolicy *p, BOOL ac, NSTimeInterval now) {
    if (!ac) p->pending=NO;
    else if (!p->onAC) {
        p->pending=p->reconnect && !p->paused;
        p->earliest=now; // Don't miss the short USB-C notification wake.
    }
    p->onAC=ac;
}
static inline BOOL TakeStart(StartPolicy *p, BOOL idle, BOOL approved, NSTimeInterval now) {
    if (!p->pending || !p->onAC || !idle || p->paused || !approved || now<p->earliest) return NO;
    p->pending=NO;
    return YES;
}
static inline void SetPause(StartPolicy *p, BOOL paused) {
    p->paused=paused;
    p->pending=NO;
}

// A single sleep request belongs to one removal. Use a continuous clock so a
// natural sleep/wake cannot leave a pending request for the next session.
typedef struct { BOOL armed; double removed; } SleepPlan;
static inline SleepPlan OnRemoval(BOOL managed, BOOL closed, BOOL paused, BOOL preexisting, double now) {
    return (SleepPlan){managed && closed && !paused && !preexisting, now};
}
static inline BOOL TakeSleep(SleepPlan *s, double now, BOOL closed, BOOL onAC, BOOL idle,
                             BOOL eligible, BOOL confirmedBattery, BOOL sleepAllowed) {
    if (!s->armed) return NO;
    double age=now-s->removed;
    if (!closed || onAC || !eligible || age<0 || age>5) s->armed=NO;
    if (!s->armed || !idle || age<0.6 || !confirmedBattery || !sleepAllowed) return NO;
    s->armed=NO;
    return YES;
}

// A failed frame during wake must not release the power lease. A persistent
// failure must not keep the Mac awake forever either.
typedef struct { double since; unsigned nudges, rebuilds; BOOL active; } ScreenRecovery;
typedef NS_ENUM(int, RepairAction) { WaitForScreen, WakeScreen, ResetMode, RebuildScreen, EndRecovery };
static inline RepairAction NextRepair(ScreenRecovery *r, double now, BOOL ready, BOOL closed) {
    if (ready) { *r=(ScreenRecovery){0}; return WaitForScreen; }
    if (!r->active) *r=(ScreenRecovery){.active=YES,.since=now};
    double age=now-r->since;
    if (age>=32) return EndRecovery;
    if (r->rebuilds<2 && age >= (r->rebuilds ? 18 : 8)) {
        r->rebuilds++;
        return RebuildScreen;
    }
    static const double schedule[]={0,2,5,11,21};
    if (r->nudges<sizeof(schedule)/sizeof(*schedule) && age>=schedule[r->nudges]) {
        r->nudges++;
        return closed ? WakeScreen : ResetMode;
    }
    return WaitForScreen;
}
