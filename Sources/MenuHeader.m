// SPDX-License-Identifier: MIT
#import "MenuHeader.h"

static NSTextField *label(CGRect frame, NSFont *font, NSColor *color) {
    NSTextField *field = [NSTextField labelWithString:@""];
    field.font = font;
    field.textColor = color;
    field.frame = frame;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.autoresizingMask = NSViewWidthSizable;
    return field;
}

static NSImageView *icon(CGFloat y) {
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(14, y, 21, 20)];
    view.imageScaling = NSImageScaleProportionallyDown;
    [view setAccessibilityElement:NO];
    return view;
}

@implementation BLMenuHeader {
    NSImageView *_stateIcon, *_sourceIcon;
    NSTextField *_state, *_battery, *_source, *_detail;
    NSString *_sourceSymbol;
}

- (BOOL)isFlipped { return YES; }

- (instancetype)init {
    // Leave room for the longest English warning and three-digit power values.
    const CGFloat width = 306;
    if ((self = [super initWithFrame:NSMakeRect(0, 0, width, 86)])) {
        _stateIcon = icon(8);
        _sourceIcon = icon(36);
        _sourceIcon.contentTintColor = NSColor.secondaryLabelColor;
        _state = label(NSMakeRect(40, 9, width - 103, 20),
                       [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], NSColor.labelColor);
        _battery = label(NSMakeRect(width - 62, 10, 48, 18),
                         [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium],
                         NSColor.secondaryLabelColor);
        _battery.alignment = NSTextAlignmentRight;
        _battery.autoresizingMask = NSViewMinXMargin;
        _source = label(NSMakeRect(40, 37, width - 52, 18),
                        [NSFont systemFontOfSize:13], NSColor.labelColor);
        _detail = label(NSMakeRect(40, 57, width - 52, 18),
                        [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular],
                        NSColor.secondaryLabelColor);
        for (NSView *view in @[_stateIcon, _state, _battery, _sourceIcon, _source, _detail])
            [self addSubview:view];
    }
    return self;
}

- (void)showStatus:(NSString *)status symbol:(NSString *)symbol tint:(NSColor *)tint percent:(int)percent {
    _state.stringValue = status;
    _stateIcon.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    _stateIcon.contentTintColor = tint;
    NSString *level = percent >= 0 && percent <= 100 ? [NSString stringWithFormat:@"%d%%", percent] : @"";
    _battery.stringValue = level;
    _battery.accessibilityLabel = level.length ?
        [NSString stringWithFormat:NSLocalizedString(@"battery.level", nil), percent] : @"";
}

- (void)showSource:(NSString *)source symbol:(NSString *)symbol detail:(NSString *)detail {
    if (![_source.stringValue isEqualToString:source])
        _source.stringValue = source;
    if (![_sourceSymbol isEqualToString:symbol]) {
        _sourceSymbol = [symbol copy];
        _sourceIcon.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    }
    if (![_detail.stringValue isEqualToString:detail])
        _detail.stringValue = detail;
}
@end
