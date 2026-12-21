// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>

// Presentation only. Lid and sleep decisions use the macOS power source API.
typedef NS_ENUM(NSInteger, BLPowerKind) {
    BLPowerExternal,
    BLPowerUSB,
    BLPowerDisplay,
    BLPowerMagSafe,
};

typedef struct {
    BLPowerKind kind;
    NSInteger watts;      // Negotiated capacity, rounded as in System Information. Zero if unavailable.
    NSInteger incomingMW; // Sampled system input, including charging. Negative if unavailable.
} BLPowerInput;

BLPowerInput BLReadPowerInput(void);
NSString *BLPowerLabel(BLPowerInput input);
NSString *BLPowerDescription(BLPowerInput input);
BLPowerInput BLDecodePowerInput(NSArray<NSDictionary *> *sources, NSArray<NSDictionary *> *displays,
                                NSNumber *adapterWatts, NSNumber *incomingMW);
