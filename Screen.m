#import "Screen.h"

// CoreGraphics does not publish headers for these classes. Look them up at runtime.
@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic) unsigned int serialNumber, vendorID, productID;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) CGPoint whitePoint, redPrimary, greenPrimary, bluePrimary;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)hz;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, copy) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
@end

@implementation RemoteScreen {
    CGVirtualDisplay *_screen;
}
- (instancetype)initWithRetina:(BOOL)retina {
    if (!(self = [super init])) return nil;
    _retina = retina;
    @try {
        CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        d.name = @"LidScreen";
        d.queue = dispatch_get_main_queue();
        d.vendorID = 0x4c53;
        d.productID = retina ? 0x1082 : 0x1081;
        d.serialNumber = retina ? 0x4c530102 : 0x4c530101;
        d.maxPixelsWide = retina ? 3840 : 1920;
        d.maxPixelsHigh = retina ? 2160 : 1080;
        d.sizeInMillimeters = CGSizeMake(531, 299);
        d.whitePoint = CGPointMake(0.3127, 0.3290);
        d.redPrimary = CGPointMake(0.640, 0.330);
        d.greenPrimary = CGPointMake(0.300, 0.600);
        d.bluePrimary = CGPointMake(0.150, 0.060);
        CGVirtualDisplayMode *mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                                     initWithWidth:1920 height:1080 refreshRate:60.0];
        CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        if (!d || !mode || !settings) return nil;
        settings.hiDPI = retina ? 1 : 0;
        settings.modes = @[mode];
        _screen = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
        if (!_screen || ![_screen applySettings:settings] || !_screen.displayID) return nil;
        _displayID = _screen.displayID;
    } @catch (NSException *exception) {
        NSLog(@"LidScreen: %@", exception.reason);
        return nil;
    }
    return self;
}
- (void)disconnect {
    _screen = nil;
    _displayID = kCGNullDirectDisplay;
}
- (BOOL)matches:(CGDisplayModeRef)mode {
    return mode && CGDisplayModeGetWidth(mode) == 1920 && CGDisplayModeGetHeight(mode) == 1080 &&
        CGDisplayModeGetPixelWidth(mode) == (_retina ? 3840 : 1920) &&
        CGDisplayModeGetPixelHeight(mode) == (_retina ? 2160 : 1080) &&
        fabs(CGDisplayModeGetRefreshRate(mode)-60) < 0.1;
}
- (BOOL)ready {
    if (!_displayID || !CGDisplayIsActive(_displayID) || CGDisplayIsInMirrorSet(_displayID)) return NO;
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(_displayID);
    BOOL ok = [self matches:m];
    if (m) CGDisplayModeRelease(m);
    return ok;
}
- (BOOL)selectRequestedMode {
    if (self.ready) return YES;
    if (!_displayID || !CGDisplayIsOnline(_displayID) || CGDisplayIsInMirrorSet(_displayID)) return NO;
    NSDictionary *opts = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes:@YES};
    NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(_displayID, (__bridge CFDictionaryRef)opts));
    for (id entry in modes) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)entry;
        if (![self matches:m]) continue;
        CGDisplayConfigRef config = NULL;
        if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) return NO;
        if (CGConfigureDisplayWithDisplayMode(config, _displayID, m, NULL) != kCGErrorSuccess) {
            CGCancelDisplayConfiguration(config);
            return NO;
        }
        return CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly) == kCGErrorSuccess;
    }
    return NO;
}
- (NSString *)modeDescription {
    CGDisplayModeRef m = _displayID ? CGDisplayCopyDisplayMode(_displayID) : NULL;
    if (!m) return @"디스플레이를 찾을 수 없습니다.";
    NSString *s = [NSString stringWithFormat:@"%zu × %zu  ·  %zu × %zu px  ·  %.2f Hz",
                   CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m),
                   CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m),
                   CGDisplayModeGetRefreshRate(m)];
    CGDisplayModeRelease(m);
    return s;
}
@end

BOOL ArrangePair(CGDirectDisplayID virtualID, BOOL makeVirtualMain) {
    uint32_t count = 0;
    CGDirectDisplayID ids[3] = {0};
    if (CGGetOnlineDisplayList(3, ids, &count) || count != 2) return NO;
    if (ids[0] != virtualID && ids[1] != virtualID) return NO;
    CGDirectDisplayID panel = ids[0] == virtualID ? ids[1] : ids[0];
    if (!CGDisplayIsBuiltin(panel) || !CGDisplayIsActive(panel) || !CGDisplayIsActive(virtualID) ||
        CGDisplayIsInMirrorSet(panel) || CGDisplayIsInMirrorSet(virtualID)) return NO;
    CGDirectDisplayID main = makeVirtualMain ? virtualID : panel;
    CGDirectDisplayID other = makeVirtualMain ? panel : virtualID;
    if (CGMainDisplayID() != other) return NO;
    CGDisplayConfigRef config = NULL;
    if (CGBeginDisplayConfiguration(&config)) return NO;
    if (CGConfigureDisplayOrigin(config, main, 0, 0) ||
        CGConfigureDisplayOrigin(config, other, (int32_t)CGDisplayBounds(main).size.width, 0)) {
        CGCancelDisplayConfiguration(config);
        return NO;
    }
    return CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly) == kCGErrorSuccess;
}
