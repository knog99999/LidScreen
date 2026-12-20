#import "Shared.h"
#import <ServiceManagement/ServiceManagement.h>

SMAppService *PowerService(void);
BOOL SetLogin(BOOL enabled, NSError **error);
int ServiceCommand(NSString *option);

@interface SessionPower : NSObject
@property(nonatomic, readonly) BOOL managed, preexisting, alive, restoring, restored, ready;
- (BOOL)begin:(BOOL)closedMode;
- (void)wakeForCharger;
- (void)stop;
@end

BOOL BatteryConfirmed(void);
BOOL RequestClosedLidSleep(void);
