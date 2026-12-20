#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface RemoteScreen : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
@property(nonatomic, readonly) BOOL retina;
@property(nonatomic, readonly) BOOL ready;
@property(nonatomic, readonly) NSString *modeDescription;
- (instancetype)initWithRetina:(BOOL)retina;
- (BOOL)selectRequestedMode;
- (void)disconnect;
@end

// With the lid closed, some systems keep the panel online even with no image.
// Apply a temporary layout only when these are the only two displays.
BOOL ArrangePair(CGDirectDisplayID virtualID, BOOL makeVirtualMain);
