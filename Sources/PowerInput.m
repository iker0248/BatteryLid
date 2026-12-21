// SPDX-License-Identifier: MIT
#import "PowerInput.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/ps/IOPowerSources.h>
#include <math.h>

static NSInteger valueInRange(id number, NSInteger min, NSInteger max) {
    if (![number isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID())
        return -1;
    double value = [number doubleValue];
    return value >= min && value <= max ? (NSInteger)llround(value) : -1;
}

static NSInteger portNumber(NSDictionary *entry) {
    NSNumber *number = entry[@"ParentBuiltInPortNumber"];
    NSInteger port = valueInRange(number, 0, 255);
    return port >= 0 && number.doubleValue == port ? port : -1;
}

static BOOL hasDirectDisplay(NSDictionary *port, NSArray<NSDictionary *> *displays) {
    NSInteger number = portNumber(port);
    if (number < 0)
        return NO;
    BOOL found = NO;
    for (NSDictionary *d in displays) {
        if (![d[@"Active"] isEqual:@YES] || ![d[@"ParentBuiltInPortTypeDescription"] isEqual:@"USB-C"] ||
            portNumber(d) != number)
            continue;
        // A hub, tunnel or multi-stream link cannot identify the device supplying power.
        if (found || ![d[@"Tunneled"] isEqual:@NO] || d[@"BranchDeviceID"] || d[@"BranchDeviceOUI"] ||
            valueInRange(d[@"SinkCount"], 1, 1) != 1)
            return NO;
        found = YES;
    }
    return found;
}

BLPowerInput BLDecodePowerInput(NSArray<NSDictionary *> *sources, NSArray<NSDictionary *> *displays,
                                NSNumber *adapterWatts, NSNumber *incomingMW) {
    NSInteger watts = valueInRange(adapterWatts, 1, 1000);
    BLPowerInput result = {BLPowerExternal, MAX(watts, 0), valueInRange(incomingMW, 0, 1000000)};
    NSDictionary *selected = nil;
    for (NSDictionary *s in sources) {
        id option = s[@"WinningPowerSourceOption"];
        if (![option isKindOfClass:NSDictionary.class] || ![option count])
            continue;
        if (selected)
            return result; // Power handoff in progress.
        selected = s;
    }
    if (!selected)
        return result;

    NSDictionary *contract = selected[@"WinningPowerSourceOption"];
    NSInteger limit = valueInRange(contract[@"Max Power (mW)"], 1, 1000000);
    if (limit < 0) {
        NSInteger mv = valueInRange(contract[@"Voltage (mV)"], 1, 50000);
        NSInteger ma = valueInRange(contract[@"Max Current (mA)"], 1, 10000);
        if (mv > 0 && ma > 0)
            limit = mv * ma / 1000;
    }
    // Prefer the contract on this port. Adapter details can lag behind a change of source.
    if (limit > 0)
        result.watts = (limit + 500) / 1000;
    id type = selected[@"ParentBuiltInPortTypeDescription"];
    if ([type isKindOfClass:NSString.class] && [type hasPrefix:@"MagSafe"])
        result.kind = BLPowerMagSafe;
    else if ([type isEqual:@"USB-C"])
        result.kind = hasDirectDisplay(selected, displays) ? BLPowerDisplay : BLPowerUSB;
    return result;
}

static id readKey(io_registry_entry_t entry, NSString *key) {
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(entry, (__bridge CFStringRef)key, NULL, 0));
}

// Only read fields needed for the menu. Never collect EDID, serial numbers or full device trees.
static NSArray *readPorts(const char *className, NSArray<NSString *> *keys) {
    io_iterator_t iter = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iter) != KERN_SUCCESS)
        return @[];
    NSMutableArray *entries = [NSMutableArray array];
    io_service_t entry;
    while ((entry = IOIteratorNext(iter))) {
        NSMutableDictionary *row = [NSMutableDictionary dictionary];
        for (NSString *key in keys) {
            id value = readKey(entry, key);
            if (value)
                row[key] = value;
        }
        [entries addObject:row];
        IOObjectRelease(entry);
    }
    IOObjectRelease(iter);
    return entries;
}

BLPowerInput BLReadPowerInput(void) {
    NSDictionary *adapter = CFBridgingRelease(IOPSCopyExternalPowerAdapterDetails());
    NSArray *sources = readPorts(
        "IOPortFeaturePowerSource",
        @[ @"WinningPowerSourceOption", @"ParentBuiltInPortTypeDescription", @"ParentBuiltInPortNumber" ]);
    NSArray *displays = readPorts("IOPortTransportStateDisplayPort", @[
        @"ParentBuiltInPortTypeDescription", @"ParentBuiltInPortNumber", @"Active", @"Tunneled", @"SinkCount",
        @"BranchDeviceID", @"BranchDeviceOUI"
    ]);
    io_service_t battery =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
    NSNumber *incoming = nil;
    if (battery) {
        id data = readKey(battery, @"PowerTelemetryData");
        if ([data isKindOfClass:NSDictionary.class])
            incoming = data[@"SystemPowerIn"];
        IOObjectRelease(battery);
    }
    return BLDecodePowerInput(sources, displays, adapter[@kIOPSPowerAdapterWattsKey], incoming);
}

NSString *BLPowerDescription(BLPowerInput input) {
    switch (input.kind) {
    case BLPowerMagSafe:
        return @"MagSafe";
    case BLPowerDisplay:
        return @"display";
    case BLPowerUSB:
        return @"USB-C";
    default:
        return @"external";
    }
}

NSString *BLPowerLabel(BLPowerInput input) {
    NSString *name;
    switch (input.kind) {
    case BLPowerMagSafe:
        name = NSLocalizedString(@"input.magsafe", nil);
        break;
    case BLPowerDisplay:
        name = NSLocalizedString(@"input.display", nil);
        break;
    case BLPowerUSB:
        name = NSLocalizedString(@"input.usbc", nil);
        break;
    default:
        name = NSLocalizedString(@"input.external", nil);
        break;
    }
    NSString *label =
        input.watts > 0 ? [NSString stringWithFormat:@"%@ %ld W", name, (long)input.watts] : name;
    if (input.incomingMW >= 0)
        label =
            [label stringByAppendingFormat:NSLocalizedString(@"input.now", nil), input.incomingMW / 1000.0];
    return label;
}
