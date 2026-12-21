// SPDX-License-Identifier: MIT
#import <AppKit/AppKit.h>

// A read-only header. All controls below it remain native, keyboard-accessible menu items.
@interface BLMenuHeader : NSView
- (void)showStatus:(NSString *)status symbol:(NSString *)symbol tint:(NSColor *)tint percent:(int)percent;
- (void)showSource:(NSString *)source symbol:(NSString *)symbol detail:(NSString *)detail;
@end
