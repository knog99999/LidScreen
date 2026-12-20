#import <AppKit/AppKit.h>

static NSColor *rgb(int value) {
    return [NSColor colorWithSRGBRed:((value >> 16) & 255)/255.0 green:((value >> 8)&255)/255.0 blue:(value&255)/255.0 alpha:1];
}
static NSBezierPath *box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x,y,w,h) xRadius:radius yRadius:radius];
}
static void draw(void) {
    NSGradient *bg = [[NSGradient alloc] initWithStartingColor:rgb(0x0A2E88) endingColor:rgb(0x278AFF)];
    [bg drawInBezierPath:box(92,92,840,840,198) angle:62];
    NSBezierPath *rim = box(231,334,562,409,47);
    [rgb(0xFAFFFF) setStroke];
    rim.lineWidth=35;
    [rim stroke];
    [rgb(0xFCFFFF) setFill];
    [box(424,249,176,27,13) fill];
    [box(496,260,32,72,0) fill];
    NSBezierPath *arrow=[NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(407,463)];
    [arrow lineToPoint:NSMakePoint(580,625)];
    [arrow lineToPoint:NSMakePoint(443,625)];
    [arrow moveToPoint:NSMakePoint(580,625)];
    [arrow lineToPoint:NSMakePoint(580,493)];
    arrow.lineCapStyle = NSLineCapStyleRound;
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    arrow.lineWidth=46;
    [rgb(0x94FFEB) setStroke];
    [arrow stroke];
    [rgb(0x0B4AB5) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(675,242,190,190)] fill];
    [rgb(0x76FFCB) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(704,271,132,132)] fill];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if(argc!=2) return 1;
        const char *kinds[]={"icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"};
        unsigned int index=0;
        NSMutableData *file = [NSMutableData dataWithBytes:"icns    " length:8];
        for(NSNumber *n in @[@16,@32,@128,@256,@512]) {
            for (NSInteger scale=1;scale<=2;scale++) {
                NSInteger size=n.integerValue*scale;
                NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                NSGraphicsContext *ctx=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
                [NSGraphicsContext setCurrentContext:ctx];
                CGContextScaleCTM(ctx.CGContext, size/1024.,size/1024.);
                draw();
                [NSGraphicsContext setCurrentContext:nil];
                NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                if (!png) return 2;
                uint32_t length = CFSwapInt32HostToBig((uint32_t)png.length+8);
                [file appendBytes:kinds[index++] length:4];
                [file appendBytes:&length length:4];
                [file appendData:png];
            }
        }
        uint32_t total = CFSwapInt32HostToBig((uint32_t)file.length);
        [file replaceBytesInRange:NSMakeRange(4,4) withBytes:&total];
        if (![file writeToFile:@(argv[1]) atomically:YES]) return 3;
    }
    return 0;
}
