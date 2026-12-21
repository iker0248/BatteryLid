#import <AppKit/AppKit.h>
static NSColor *color(int hex, CGFloat a) {
    return [NSColor colorWithSRGBRed:((hex >> 16) & 255) / 255.0
                               green:((hex >> 8) & 255) / 255.0
                                blue:(hex & 255) / 255.0
                               alpha:a];
}
static NSBezierPath *rect(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat r) {
    return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, y, w, h) xRadius:r yRadius:r];
}
static void fill(NSBezierPath *p, int c, CGFloat a) {
    [color(c, a) setFill];
    [p fill];
}
static void stroke(NSBezierPath *p, int c, CGFloat a, CGFloat w) {
    [color(c, a) setStroke];
    p.lineWidth = w;
    p.lineCapStyle = NSLineCapStyleRound;
    p.lineJoinStyle = NSLineJoinStyleRound;
    [p stroke];
}
static void gradient(NSBezierPath *p, int a, int b, CGFloat angle) {
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:color(a, 1) endingColor:color(b, 1)];
    [g drawInBezierPath:p angle:angle];
}
static void text(NSString *s, CGFloat x, CGFloat y, CGFloat size, CGFloat weight, int hex, CGFloat spacing) {
    NSDictionary *a = @{
        NSFontAttributeName : [NSFont systemFontOfSize:size weight:weight],
        NSForegroundColorAttributeName : color(hex, 1),
        NSKernAttributeName : @(spacing)
    };
    NSSize m = [s sizeWithAttributes:a];
    [s drawAtPoint:NSMakePoint(x - m.width * .5, y - m.height * .5) withAttributes:a];
}
static void art(int side, int h, int scale, NSString *file, void (^drawing)(void)) {
    NSBitmapImageRep *im = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                   pixelsWide:side * scale
                                                                   pixelsHigh:h * scale
                                                                bitsPerSample:8
                                                              samplesPerPixel:4
                                                                     hasAlpha:YES
                                                                     isPlanar:NO
                                                               colorSpaceName:NSCalibratedRGBColorSpace
                                                                  bytesPerRow:0
                                                                 bitsPerPixel:0];
    im.size = NSMakeSize(side, h);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:im]];
    drawing();
    [NSGraphicsContext restoreGraphicsState];
    [[im representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES];
}
static void icon(void) {
    NSBezierPath *bg = rect(100, 100, 824, 824, 186);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowOffset = NSMakeSize(0, -14);
    shadow.shadowBlurRadius = 24;
    shadow.shadowColor = color(0x0b2125, .32);
    [shadow set];
    fill(bg, 0x095d64, 1);
    [NSGraphicsContext restoreGraphicsState];
    gradient(bg, 0x082339, 0x098479, 74);
    [NSGraphicsContext saveGraphicsState];
    [bg addClip];
    NSGradient *glow = [[NSGradient alloc] initWithStartingColor:color(0x4cf8c2, .45)
                                                     endingColor:color(0x2ba391, 0)];
    [glow drawFromCenter:NSMakePoint(215, 912)
                  radius:15
                toCenter:NSMakePoint(215, 912)
                  radius:700
                 options:NSGradientDrawsBeforeStartingLocation];
    [NSGraphicsContext restoreGraphicsState];
    stroke(rect(104, 104, 816, 816, 182), 0xffffff, .25, 5);
    NSBezierPath *display = rect(229, 343, 566, 392, 50);
    [NSGraphicsContext saveGraphicsState];
    shadow.shadowBlurRadius = 22;
    shadow.shadowOffset = NSMakeSize(0, -12);
    [shadow set];
    fill(display, 0x01101b, 1);
    [NSGraphicsContext restoreGraphicsState];
    gradient(display, 0x99cfcf, 0xf2fffd, 89);
    gradient(rect(257, 367, 510, 340, 27), 0x09263a, 0x10464e, 62);
    NSBezierPath *base = [NSBezierPath bezierPath];
    [base moveToPoint:NSMakePoint(175, 352)];
    [base lineToPoint:NSMakePoint(849, 352)];
    [base curveToPoint:NSMakePoint(777, 290)
         controlPoint1:NSMakePoint(851, 313)
         controlPoint2:NSMakePoint(817, 290)];
    [base lineToPoint:NSMakePoint(247, 290)];
    [base curveToPoint:NSMakePoint(175, 352)
         controlPoint1:NSMakePoint(207, 290)
         controlPoint2:NSMakePoint(173, 313)];
    [base closePath];
    gradient(base, 0x7db1bc, 0xf2ffff, 90);
    fill(rect(456, 332, 112, 20, 10), 0x68959b, .84);
    NSBezierPath *battery = rect(362, 462, 278, 148, 32);
    [battery setWindingRule:NSWindingRuleEvenOdd];
    NSBezierPath *bolt = [NSBezierPath bezierPath];
    [bolt moveToPoint:NSMakePoint(528, 599)];
    [bolt lineToPoint:NSMakePoint(448, 526)];
    [bolt lineToPoint:NSMakePoint(495, 526)];
    [bolt lineToPoint:NSMakePoint(476, 473)];
    [bolt lineToPoint:NSMakePoint(554, 546)];
    [bolt lineToPoint:NSMakePoint(509, 546)];
    [bolt closePath];
    [battery appendBezierPath:bolt];
    gradient(battery, 0x55eac2, 0xc5ffd8, 72);
    fill(rect(654, 504, 22, 64, 10), 0x8ef7cc, 1);
}
static void backdrop(void) {
    gradient(rect(0, 0, 620, 370, 0), 0xe5f4f1, 0xf8fbfb, 52);
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:color(0xc4ece0, .7)
                                                  endingColor:color(0xf8fbfb, 0)];
    [g drawFromCenter:NSMakePoint(600, 365)
               radius:1
             toCenter:NSMakePoint(600, 365)
               radius:310
              options:NSGradientDrawsBeforeStartingLocation];
    text(@"BatteryLid", 310, 314, 32, NSFontWeightBold, 0x10353b, -.95);
    text(@"Drag BatteryLid to Applications", 310, 272, 16, NSFontWeightMedium, 0x335b60, -.18);
    text(@"将 BatteryLid 拖到「应用程序」", 310, 248, 14, NSFontWeightRegular, 0x437074, 0);
    NSBezierPath *arrow = [NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(280, 146)];
    [arrow lineToPoint:NSMakePoint(340, 146)];
    [arrow moveToPoint:NSMakePoint(323, 163)];
    [arrow lineToPoint:NSMakePoint(340, 146)];
    [arrow lineToPoint:NSMakePoint(323, 129)];
    stroke(arrow, 0x168779, 1, 5);
}
int main(void) {
    @autoreleasepool {
        [NSFileManager.defaultManager createDirectoryAtPath:@"BatteryLid.iconset"
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:nil];
        for (NSNumber *size in @[ @16, @32, @128, @256, @512 ]) {
            int n = size.intValue;
            for (int i = 1; i <= 2; ++i) {
                NSString *name = [NSString
                    stringWithFormat:@"BatteryLid.iconset/icon_%dx%d%@.png", n, n, i == 1 ? @"" : @"@2x"];
                art(n * i, n * i, 1, name, ^{
                    NSAffineTransform *tr = [NSAffineTransform transform];
                    [tr scaleBy:n * i / 1024.0];
                    [tr concat];
                    icon();
                });
            }
        }
        art(620, 370, 1, @"Installer.png", ^{
            backdrop();
        });
        art(620, 370, 2, @"Installer@2x.png", ^{
            backdrop();
        });
    }
    return 0;
}
