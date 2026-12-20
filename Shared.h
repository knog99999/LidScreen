#import <Foundation/Foundation.h>
#import <xpc/xpc.h>

#define LS_SERVICE "local.lidscreen.power"
#define LS_APP_PATH @"/Applications/LidScreen.app"
#define LS_HELPER_PATH LS_APP_PATH @"/Contents/MacOS/LidScreenPower"
#define LS_AGENT_PLIST @"local.lidscreen.power.plist"

BOOL ExternalPower(void);
NSNumber *PowerFlag(NSString *name);
BOOL RequirePeer(xpc_connection_t connection, NSString *path);
typedef NS_ENUM(int64_t, PowerRequest) { CheckService=1, BeginSession, PingSession, EndSession };
typedef NS_ENUM(int64_t, PowerReply) { Refused=0, Available, EnabledHere, AlreadyEnabled, Released };
