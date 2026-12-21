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

// Device trees commonly encode this as NUL-terminated ASCII. Never guess the side
// from a port index or pass an arbitrary registry value through to the menu.
static BLPortLocation decodeLocation(id raw) {
    if ([raw isKindOfClass:NSData.class]) {
        NSData *data = raw;
        NSUInteger length = data.length;
        if (!length || length > 32)
            return BLPortUnknown;
        const uint8_t *bytes = data.bytes;
        while (length && bytes[length - 1] == 0)
            --length;
        raw = [[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding];
    }
    if (![raw isKindOfClass:NSString.class])
        return BLPortUnknown;
    if ([raw isEqualToString:@"left"])
        return BLPortLeft;
    if ([raw isEqualToString:@"left-back"])
        return BLPortLeftBack;
    if ([raw isEqualToString:@"left-front"])
        return BLPortLeftFront;
    if ([raw isEqualToString:@"right"])
        return BLPortRight;
    if ([raw isEqualToString:@"right-back"])
        return BLPortRightBack;
    if ([raw isEqualToString:@"right-front"])
        return BLPortRightFront;
    return BLPortUnknown;
}

static BOOL hasDirectDisplay(NSDictionary *port, NSArray<NSDictionary *> *displays) {
    NSInteger number = portNumber(port);
    if (number < 0)
        return NO;
    BOOL found = NO;
    for (NSDictionary *d in displays) {
        if (![d isKindOfClass:NSDictionary.class])
            continue;
        if (![d[@"Active"] isEqual:@YES] || ![d[@"ParentBuiltInPortTypeDescription"] isEqual:@"USB-C"] ||
            portNumber(d) != number)
            continue;
        // A hub, tunnel or multi-stream link cannot identify the device supplying power.
        if (found || (d[@"ParentPortBuiltIn"] && ![d[@"ParentPortBuiltIn"] isEqual:@YES]) ||
            ![d[@"Tunneled"] isEqual:@NO] || d[@"BranchDeviceID"] || d[@"BranchDeviceOUI"] ||
            valueInRange(d[@"SinkCount"], 1, 1) != 1)
            return NO;
        found = YES;
    }
    return found;
}

static BOOL hasContract(id option) {
    return [option isKindOfClass:NSDictionary.class] && [option count] > 0;
}

static NSDictionary *selectedSource(NSArray<NSDictionary *> *sources) {
    NSDictionary *selected = nil;
    for (NSDictionary *s in sources) {
        if (![s isKindOfClass:NSDictionary.class])
            continue;
        if (!hasContract(s[@"WinningPowerSourceOption"]))
            continue;
        if (selected)
            return nil; // Power handoff in progress.
        selected = s;
    }
    return selected;
}

BLPowerInput BLDecodePowerInput(NSArray<NSDictionary *> *sources, NSArray<NSDictionary *> *displays,
                                NSNumber *adapterWatts, NSNumber *incomingMW) {
    NSInteger watts = valueInRange(adapterWatts, 1, 1000);
    BLPowerInput result = {BLPowerExternal, MAX(watts, 0), valueInRange(incomingMW, 0, 1000000),
                           BLPortUnknown};
    NSDictionary *selected = selectedSource(sources);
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
    else if ([type isEqual:@"USB-C"]) {
        result.location = decodeLocation(selected[@"port-location"]);
        result.kind = hasDirectDisplay(selected, displays) ? BLPowerDisplay : BLPowerUSB;
    }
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
    BOOL powerSources = [keys containsObject:@"WinningPowerSourceOption"];
    io_service_t entry;
    while ((entry = IOIteratorNext(iter))) {
        // Avoid reading connector details for all of the non-selected power sources.
        id contract = powerSources ? readKey(entry, @"WinningPowerSourceOption") : nil;
        if (powerSources && !hasContract(contract)) {
            IOObjectRelease(entry);
            continue;
        }
        NSMutableDictionary *row = [NSMutableDictionary dictionary];
        for (NSString *key in keys) {
            id value = [key isEqual:@"WinningPowerSourceOption"] ? contract : readKey(entry, key);
            if (value)
                row[key] = value;
        }
        if (powerSources && [row[@"ParentBuiltInPortTypeDescription"] isEqual:@"USB-C"]) {
            row[@"port-location"] = CFBridgingRelease(IORegistryEntrySearchCFProperty(
                entry, kIOServicePlane, CFSTR("port-location"), NULL,
                kIORegistryIterateParents | kIORegistryIterateRecursively));
        }
        if (row.count)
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
    NSArray *displays = @[];
    NSDictionary *selected = selectedSource(sources);
    if ([selected[@"ParentBuiltInPortTypeDescription"] isEqual:@"USB-C"] && portNumber(selected) >= 0) {
        displays = readPorts("IOPortTransportStateDisplayPort", @[
            @"ParentBuiltInPortTypeDescription", @"ParentBuiltInPortNumber", @"ParentPortBuiltIn",
            @"Active", @"Tunneled", @"SinkCount", @"BranchDeviceID", @"BranchDeviceOUI"
        ]);
    }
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

static NSString *locationLabel(BLPortLocation location) {
    switch (location) {
    case BLPortLeft:
        return NSLocalizedString(@"port.left", nil);
    case BLPortLeftBack:
        return NSLocalizedString(@"port.leftBack", nil);
    case BLPortLeftFront:
        return NSLocalizedString(@"port.leftFront", nil);
    case BLPortRight:
        return NSLocalizedString(@"port.right", nil);
    case BLPortRightBack:
        return NSLocalizedString(@"port.rightBack", nil);
    case BLPortRightFront:
        return NSLocalizedString(@"port.rightFront", nil);
    default:
        return nil;
    }
}

NSString *BLPowerSourceLabel(BLPowerInput input) {
    NSString *location = locationLabel(input.location);
    switch (input.kind) {
    case BLPowerMagSafe:
        return NSLocalizedString(@"input.magsafe", nil);
    case BLPowerDisplay: {
        NSString *display = NSLocalizedString(@"input.display", nil);
        return location ? [NSString stringWithFormat:@"%@ · %@ USB-C", display, location] : display;
    }
    case BLPowerUSB: {
        NSString *usb = NSLocalizedString(@"input.usbc", nil);
        return location ? [NSString stringWithFormat:@"%@ %@", location, usb] : usb;
    }
    default:
        return NSLocalizedString(@"input.external", nil);
    }
}

NSString *BLPowerWattsLabel(BLPowerInput input) {
    NSMutableArray *parts = [NSMutableArray arrayWithCapacity:2];
    if (input.watts > 0)
        [parts addObject:[NSString stringWithFormat:NSLocalizedString(@"input.limit", nil),
                                                   (long)input.watts]];
    if (input.incomingMW >= 0)
        [parts addObject:[NSString stringWithFormat:NSLocalizedString(@"input.now", nil),
                                                   input.incomingMW / 1000.0]];
    return [parts componentsJoinedByString:@"  ·  "];
}

NSString *BLPowerLabel(BLPowerInput input) {
    NSString *source = BLPowerSourceLabel(input);
    NSString *watts = BLPowerWattsLabel(input);
    return watts.length ? [NSString stringWithFormat:@"%@  ·  %@", source, watts] : source;
}
