// SPDX-License-Identifier: MIT
#import "PowerInput.h"
#include <math.h>
#include <stdio.h>

// Use synthetic registry rows only. Never call BLReadPowerInput from this test.
static NSUInteger checks, failures;

static NSDictionary *port(NSString *type, NSNumber *number, id option) {
    return @{
        @"ParentBuiltInPortTypeDescription" : type,
        @"ParentBuiltInPortNumber" : number,
        @"WinningPowerSourceOption" : option
    };
}

// nil removes a field, which is distinct from providing a malformed value.
static NSDictionary *changing(NSDictionary *row, NSString *key, id value) {
    NSMutableDictionary *copy = [row mutableCopy];
    copy[key] = value;
    return copy;
}

static void check(NSString *name, NSArray *sources, NSArray *displays, id adapter, id incoming,
                  BLPowerKind kind, NSInteger watts, NSInteger milliwatts) {
    checks++;
    BLPowerInput actual = BLDecodePowerInput(sources, displays, adapter, incoming);
    if (actual.kind == kind && actual.watts == watts && actual.incomingMW == milliwatts)
        return;
    failures++;
    fprintf(stderr, "%s: expected kind=%ld W=%ld mW=%ld, got kind=%ld W=%ld mW=%ld\n",
            name.UTF8String, (long)kind, (long)watts, (long)milliwatts,
            (long)actual.kind, (long)actual.watts, (long)actual.incomingMW);
}

static void selection(NSDictionary *usb, NSDictionary *screen) {
    NSDictionary *mag = port(@"MagSafe 3", @2, @{@"Max Power (mW)" : @96000});
    NSDictionary *idleMag = changing(mag, @"WinningPowerSourceOption", @{});
    NSDictionary *idleUSB = changing(usb, @"WinningPowerSourceOption", nil);
    NSDictionary *hdmi = changing(screen, @"ParentBuiltInPortTypeDescription", @"HDMI");
    check(@"No observations", @[], @[], nil, nil, BLPowerExternal, 0, -1);
    check(@"Display without a winner", @[idleMag, idleUSB], @[screen], @60, @0,
          BLPowerExternal, 60, 0);
    check(@"MagSafe and HDMI share a port number", @[mag], @[hdmi], @60, @7500,
          BLPowerMagSafe, 96, 7500);
    check(@"MagSafe wins despite a USB-C display", @[idleUSB, mag], @[screen], @65, @0,
          BLPowerMagSafe, 96, 0);
    check(@"USB PD wins despite MagSafe", @[idleMag, usb], @[screen], @96, nil,
          BLPowerDisplay, 65, -1);
    check(@"An idle port after the winner", @[usb, idleMag], @[], @96, nil,
          BLPowerUSB, 65, -1);
    for (NSArray *rows in @[@[usb, mag], @[mag, usb]]) {
        check(@"Two simultaneous winners are ambiguous", rows, @[screen], @85, @3200,
              BLPowerExternal, 85, 3200);
    }
    for (id invalid in @[@{}, @YES, @[], @"PD", NSNull.null]) {
        NSDictionary *row = changing(mag, @"WinningPowerSourceOption", invalid);
        check(@"Malformed option cannot win", @[row], @[screen], @45, nil, BLPowerExternal, 45, -1);
        check(@"Malformed option cannot shadow winner", @[row, usb], @[screen], nil, nil,
              BLPowerDisplay, 65, -1);
    }
    for (id type in @[@"Other", @42, NSNull.null]) {
        check(@"Unknown power connector", @[changing(usb, @"ParentBuiltInPortTypeDescription", type)],
              @[screen], nil, nil, BLPowerExternal, 65, -1);
    }
    check(@"Missing power connector", @[changing(usb, @"ParentBuiltInPortTypeDescription", nil)],
          @[screen], nil, nil, BLPowerExternal, 65, -1);
}

static void matching(NSDictionary *usb, NSDictionary *screen) {
    NSArray *winner = @[usb];
    NSString *number = @"ParentBuiltInPortNumber";
    NSDictionary *other = changing(screen, number, @3);
    NSDictionary *inactive = changing(screen, @"Active", @NO);
    check(@"Direct display", winner, @[screen], @45, @0, BLPowerDisplay, 65, 0);
    check(@"Display on a different USB-C port", winner, @[other], nil, nil, BLPowerUSB, 65, -1);
    check(@"Other ports and inactive links are irrelevant", winner, @[other, screen, inactive],
          nil, nil, BLPowerDisplay, 65, -1);
    check(@"More than one active link on one port", winner, @[screen, screen], nil, nil,
          BLPowerUSB, 65, -1);
    NSDictionary *hub = changing(screen, @"BranchDeviceID", @"synthetic");
    for (NSArray *links in @[@[hub, screen], @[screen, hub]]) {
        check(@"A direct link plus a hub is ambiguous", winner, links, nil, nil, BLPowerUSB, 65, -1);
    }
    NSDictionary *badFields = @{
        @"Active" : @[@NO, @"true", NSNull.null],
        @"Tunneled" : @[@YES, @"false", NSNull.null],
        @"SinkCount" : @[@0, @2, @YES, @"1", NSNull.null],
        @"ParentBuiltInPortTypeDescription" : @[@"HDMI", @"Other", @42],
        @"BranchDeviceID" : @[@"synthetic", @0],
        @"BranchDeviceOUI" : @[@42]
    };
    for (NSString *key in badFields) {
        for (id value in badFields[key]) {
            check([NSString stringWithFormat:@"Indirect or invalid display %@=%@", key, value],
                  winner, @[changing(screen, key, value)], nil, nil, BLPowerUSB, 65, -1);
        }
    }
    for (NSString *key in screen) {
        check([@"Missing display property " stringByAppendingString:key], winner,
              @[changing(screen, key, nil)], nil, nil, BLPowerUSB, 65, -1);
    }
    check(@"Missing source port number", @[changing(usb, number, nil)], @[screen], nil, nil,
          BLPowerUSB, 65, -1);
    check(@"Do not round a fractional source port", @[changing(usb, number, @2.1)], @[screen],
          nil, nil, BLPowerUSB, 65, -1);
    check(@"Do not round a fractional display port", winner, @[changing(screen, number, @1.9)],
          nil, nil, BLPowerUSB, 65, -1);
    for (id invalid in @[@(-1), @256, @"2", @YES, NSNull.null]) {
        check(@"Matching invalid port numbers", @[changing(usb, number, invalid)],
              @[changing(screen, number, invalid)], nil, nil, BLPowerUSB, 65, -1);
    }
    check(@"Port zero is valid", @[changing(usb, number, @0)], @[changing(screen, number, @0)],
          nil, nil, BLPowerDisplay, 65, -1);
}

static void units(void) {
    NSDictionary *electrical = @{@"Voltage (mV)" : @20000, @"Max Current (mA)" : @3250};
    NSString *power = @"Max Power (mW)";
    check(@"mV times mA yields microwatts", @[port(@"USB-C", @1, electrical)], @[], @30, @9876,
          BLPowerUSB, 65, 9876);
    for (NSNumber *limit in @[@59499, @59500]) {
        check(@"Contract takes priority and rounds to nearest watt",
              @[port(@"USB-C", @1, changing(electrical, power, limit))], @[], @100, @850,
              BLPowerUSB, limit.integerValue == 59499 ? 59 : 60, 850);
    }
    for (id bad in @[@0, @(-1), @1000001, @"65000", @YES, NSNull.null, @(NAN), @(INFINITY)]) {
        check(@"Invalid limit falls back to voltage and current",
              @[port(@"USB-C", @1, changing(electrical, power, bad))], @[], @45, nil, BLPowerUSB, 65, -1);
    }
    for (NSDictionary *option in @[
        @{@"Voltage (mV)" : @20000},
        @{@"Max Current (mA)" : @3000},
        changing(electrical, @"Voltage (mV)", @50001),
        changing(electrical, @"Max Current (mA)", @10001),
        changing(electrical, @"Voltage (mV)", @NO),
        changing(electrical, @"Max Current (mA)", @0),
        @{power : @[]}
    ]) {
        check(@"Incomplete contract uses adapter watts", @[port(@"USB-C", @1, option)], @[],
              @45, @1200, BLPowerUSB, 45, 1200);
    }
    for (id bad in @[@(-1), @YES, @NO, @[], @{}, @"42", NSNull.null, @(NAN), @(INFINITY)]) {
        check(@"Malformed telemetry is unavailable", @[], @[], bad, bad, BLPowerExternal, 0, -1);
    }
    check(@"Upper bounds", @[], @[], @1000, @1000000, BLPowerExternal, 1000, 1000000);
    check(@"Beyond bounds", @[], @[], @1001, @1000001, BLPowerExternal, 0, -1);
    check(@"Zero sampled input differs from missing input", @[], @[], @0, @0, BLPowerExternal, 0, 0);
    check(@"Adapter already reports watts", @[], @[], @67.5, @10234, BLPowerExternal, 68, 10234);
}

int main(void) {
    @autoreleasepool {
        NSDictionary *usb = port(@"USB-C", @2, @{@"Max Power (mW)" : @65000});
        NSDictionary *screen = @{
            @"ParentBuiltInPortTypeDescription" : @"USB-C",
            @"ParentBuiltInPortNumber" : @2,
            @"Active" : @YES,
            @"Tunneled" : @NO,
            @"SinkCount" : @1
        };
        selection(usb, screen);
        matching(usb, screen);
        units();
        printf("Power input: %lu checks, %lu failures\n", (unsigned long)checks, (unsigned long)failures);
        return failures != 0;
    }
}
