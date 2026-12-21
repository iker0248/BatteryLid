// SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>
#import "PowerInput.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPM.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/pwr_mgt/IOPMLibDefs.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>
#include <signal.h>
#include <sys/file.h>
#include <sys/sysctl.h>
#include <fcntl.h>
#include <unistd.h>

// All callbacks execute on the main queue. Never change system preferences here.
static const int cutoff = 10;
static io_service_t domain;
static io_connect_t powerPort;
static IONotificationPortRef notifications;
static io_object_t interest;
static CFRunLoopSourceRef source;
static IOPMAssertionID hold = kIOPMNullAssertionID;
static BOOL ownsMask, paused, stopping, sleeping;
static NSStatusItem *item;
static NSMenuItem *summary, *detail, *toggle, *history, *inputLine;
static BOOL menuOpen;
static NSString *lastSummary, *lastJSON;
static int lastLid = -1;
static BOOL sleptDuringClosure = NO, monitored = NO;
static NSDate *closedAt;
static dispatch_source_t signals[3];
static NSString *const statusFile = @"~/Library/Caches/local.batterylid.app.status.json";
static long long thisBoot;

static long long bootTime(void) {
    struct timeval boot = {0};
    size_t size = sizeof(boot);
    return sysctlbyname("kern.boottime", &boot, &size, NULL, 0) == 0 ? boot.tv_sec : 0;
}

typedef enum { unknown, battery, adapter } Supply;
typedef struct {
    Supply supply;
    int percent;
    int lid;
    int global;
    BOOL hot;
} Sample;
typedef struct {
    BOOL mask;
    BOOL idle;
} Decision;

static Decision policy(Sample s, BOOL enabled) {
    BOOL active = enabled && s.global != 1 && s.supply == battery && (s.lid == 0 || s.lid == 1) &&
                  s.percent > cutoff && s.percent <= 100 && !s.hot;
    return (Decision){active, active && s.lid == 1};
}

static int property(CFStringRef name) {
    CFTypeRef value = IORegistryEntryCreateCFProperty(domain, name, kCFAllocatorDefault, 0);
    int out = value == kCFBooleanTrue ? 1 : value == kCFBooleanFalse ? 0 : -1;
    if (value)
        CFRelease(value);
    return out;
}

static Sample readState(void) {
    Sample s = {unknown, -1, property(CFSTR("AppleClamshellState")), property(CFSTR("SleepDisabled")),
                NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious};
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info)
        return s;
    CFStringRef kind = IOPSGetProvidingPowerSourceType(info);
    if (kind && CFEqual(kind, CFSTR(kIOPMBatteryPowerKey)))
        s.supply = battery;
    else if (kind && CFEqual(kind, CFSTR(kIOPMACPowerKey)))
        s.supply = adapter;
    NSArray *list = CFBridgingRelease(IOPSCopyPowerSourcesList(info));
    for (id device in list) {
        NSDictionary *d =
            (__bridge NSDictionary *)IOPSGetPowerSourceDescription(info, (__bridge CFTypeRef)device);
        if (![d[@kIOPSTypeKey] isEqualToString:@kIOPSInternalBatteryType])
            continue;
        NSNumber *cur = d[@kIOPSCurrentCapacityKey], *max = d[@kIOPSMaxCapacityKey];
        if (cur && max.doubleValue > 0 && cur.doubleValue >= 0 && cur.doubleValue <= max.doubleValue)
            s.percent = (int)(100.0 * cur.doubleValue / max.doubleValue);
        if ([d[@kIOPSPowerSourceStateKey] isEqualToString:@kIOPSACPowerValue])
            s.supply = adapter;
        break;
    }
    CFRelease(info);
    return s;
}

static BOOL externalDisplay(void) {
    CGDirectDisplayID displays[32];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(32, displays, &count) != kCGErrorSuccess)
        return NO;
    for (uint32_t i = 0; i < count; ++i)
        if (!CGDisplayIsBuiltin(displays[i]))
            return YES;
    return NO;
}

static IOReturn lidOnly(BOOL on) {
    if (!powerPort)
        powerPort = IOPMFindPowerManagement(kIOMainPortDefault);
    if (!powerPort)
        return kIOReturnNotOpen;
    uint64_t flag = on ? 1 : 0;
    IOReturn r = IOConnectCallScalarMethod(powerPort, kPMSetClamshellSleepState, &flag, 1, NULL, NULL);
    if (r != kIOReturnSuccess) {
        IOServiceClose(powerPort);
        powerPort = IO_OBJECT_NULL;
    }
    return r;
}
// The lid bit is shared with powerd. Do not clear powerd's legitimate desktop mode.
static IOReturn releaseMask(Sample s) {
    if (!ownsMask)
        return kIOReturnSuccess;
    BOOL desktop = s.supply == adapter && externalDisplay();
    IOReturn r = desktop ? kIOReturnSuccess : lidOnly(NO);
    if (r == kIOReturnSuccess)
        ownsMask = NO;
    return r;
}

static IOReturn releaseIdle(void) {
    if (hold == kIOPMNullAssertionID)
        return kIOReturnSuccess;
    IOReturn r = IOPMAssertionRelease(hold);
    if (r == kIOReturnSuccess || r == kIOReturnNotFound) {
        hold = kIOPMNullAssertionID;
        return kIOReturnSuccess;
    }
    return r;
}

static void trackClosure(Sample s, Decision plan, IOReturn r) {
    if (s.lid == 1 && lastLid != 1) {
        closedAt = NSDate.date;
        monitored = lastLid == 0 && plan.idle && r == kIOReturnSuccess;
        sleptDuringClosure = sleeping;
    }
    if (s.lid < 0 || (s.lid == 1 && (!plan.idle || r != kIOReturnSuccess)))
        monitored = NO;
    if (s.lid == 0 && lastLid == 1 && closedAt) {
        NSInteger t = MAX(0, (NSInteger)-closedAt.timeIntervalSinceNow);
        NSString *result = sleptDuringClosure ? NSLocalizedString(@"history.sleep", nil)
                           : monitored        ? NSLocalizedString(@"history.awake", nil)
                                              : NSLocalizedString(@"history.unknown", nil);
        history.title = [NSString
            stringWithFormat:NSLocalizedString(@"history.elapsed", nil), (long)t / 60, (long)t % 60, result];
        history.hidden = NO;
        closedAt = nil;
    }
    if (s.lid >= 0)
        lastLid = s.lid;
}

// Only query port topology and live power while the menu is on screen.
// These readings never change the sleep policy or enter the status file.
static void updateInputLine(Supply supply) {
    inputLine.hidden = supply != adapter;
    if (inputLine.hidden) {
        inputLine.title = @"";
        return;
    }
    BLPowerInput input = BLReadPowerInput();
    NSString *label = BLPowerLabel(input);
    if (![inputLine.title isEqualToString:label]) {
        inputLine.title = label;
        inputLine.toolTip = NSLocalizedString(@"input.help", nil);
    }
}

static NSString *updateMenu(Sample s, Decision plan, IOReturn r) {
    NSString *text;
    if (s.global == 1)
        text = NSLocalizedString(@"state.disabled", nil);
    else if (r != kIOReturnSuccess)
        text = NSLocalizedString(@"state.failed", nil);
    else if (paused)
        text = NSLocalizedString(@"state.paused", nil);
    else if (s.supply == adapter)
        text = NSLocalizedString(@"state.ac", nil);
    else if (s.hot)
        text = NSLocalizedString(@"state.hot", nil);
    else if (s.percent < 0 || s.percent > 100 || s.supply == unknown || s.lid < 0)
        text = NSLocalizedString(@"state.unknown", nil);
    else if (s.percent <= cutoff)
        text = NSLocalizedString(@"state.low", nil);
    else if (sleeping)
        text = NSLocalizedString(@"state.sleeping", nil);
    else if (s.lid == 1)
        text = NSLocalizedString(@"state.closed", nil);
    else
        text = NSLocalizedString(@"state.open", nil);

    if (![lastSummary isEqualToString:text]) {
        lastSummary = text;
        summary.title = text;
        NSString *symbol = (r != kIOReturnSuccess || s.global == 1) ? @"exclamationmark.triangle"
                           : plan.mask                              ? @"laptopcomputer"
                                                                    : @"moon";
        NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"BatteryLid"];
        img.template = YES;
        item.button.image = img;
        item.button.title = img ? @"" : @"BatteryLid";
        item.button.toolTip = [@"BatteryLid · " stringByAppendingString:text];
    }
    NSString *pct = s.percent >= 0
                        ? [NSString stringWithFormat:NSLocalizedString(@"battery.level", nil), s.percent]
                        : @"";
    detail.title =
        [pct stringByAppendingString:[NSString
                                         stringWithFormat:NSLocalizedString(@"battery.cutoff", nil), cutoff]];
    toggle.title =
        paused ? NSLocalizedString(@"action.resume", nil) : NSLocalizedString(@"action.pause", nil);
    return text;
}

static void saveStatus(Sample s, IOReturn r, NSString *text) {
    NSDictionary *status = @{
        @"message" : text,
        @"pid" : @(getpid()),
        @"bootTime" : @(thisBoot),
        @"percent" : @(s.percent),
        @"supply" : s.supply == battery ? @"battery"
        : s.supply == adapter           ? @"AC"
                                        : @"unknown",
        @"closed" : @(s.lid),
        @"globalSleepDisabled" : @(s.global),
        @"lidMaskRequested" : @(ownsMask),
        @"idleAssertion" : @(hold != kIOPMNullAssertionID),
        @"error" : @(r),
        @"previousClosure" : history.hidden ? @"" : history.title
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:status options:NSJSONWritingSortedKeys error:nil];
    NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (![str isEqualToString:lastJSON]) {
        if ([data writeToFile:statusFile.stringByExpandingTildeInPath atomically:YES])
            lastJSON = str;
    }
}

// Arm the lid-specific switch while open. Waiting for closure can lose a race
// with the system sleep transition. Idle sleep only needs a hold once closed.
static void refresh(void) {
    if (stopping)
        return;
    Sample s = readState();
    Decision plan = policy(s, !paused);
    IOReturn r = kIOReturnSuccess;
    if (plan.mask) {
        // Reapply because powerd may rewrite this volatile bit on a power/display change.
        r = lidOnly(YES);
        if (r == kIOReturnSuccess)
            ownsMask = YES;
    }
    if (plan.idle && !sleeping && r == kIOReturnSuccess) {
        if (hold == kIOPMNullAssertionID)
            r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,
                                            kIOPMAssertionLevelOn, CFSTR("BatteryLid: lid closed on battery"),
                                            &hold);
    } else {
        IOReturn idleResult = releaseIdle();
        if (r == kIOReturnSuccess)
            r = idleResult;
    }
    if (!plan.mask) {
        IOReturn maskResult = releaseMask(s);
        if (r == kIOReturnSuccess)
            r = maskResult;
    }

    trackClosure(s, plan, r);
    NSString *text = updateMenu(s, plan, r);
    saveStatus(s, r, text);
    if (menuOpen) updateInputLine(s.supply);
}

static void cleanup(void) {
    if (stopping)
        return;
    stopping = YES;
    releaseIdle();
    if (ownsMask && domain) {
        Sample s = readState();
        for (int i = 0; i < 3 && ownsMask; i++)
            releaseMask(s);
    }
    if (powerPort)
        IOServiceClose(powerPort);
    if (interest)
        IOObjectRelease(interest);
    if (notifications)
        IONotificationPortDestroy(notifications);
    if (source) {
        CFRunLoopSourceInvalidate(source);
        CFRelease(source);
    }
    if (domain)
        IOObjectRelease(domain);
    if (!ownsMask)
        [NSFileManager.defaultManager removeItemAtPath:statusFile.stringByExpandingTildeInPath error:nil];
}

static void powerChanged(void *context) { refresh(); }

static void message(void *context, io_service_t service, natural_t type, void *arg) {
    if (type == kIOPMMessageClamshellStateChange || type == kIOPMMessageSystemPowerEventOccurred)
        refresh();
}

@interface BatteryLid : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end

@implementation BatteryLid
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    // The volatile lid flag can outlive a crash. Reconcile it on a launchd restart.
    thisBoot = bootTime();
    NSData *old = [NSData dataWithContentsOfFile:statusFile.stringByExpandingTildeInPath];
    id prior = old ? [NSJSONSerialization JSONObjectWithData:old options:0 error:nil] : nil;
    if ([prior isKindOfClass:NSDictionary.class] && thisBoot > 0 &&
        [@(thisBoot) isEqual:prior[@"bootTime"]] && [@YES isEqual:prior[@"lidMaskRequested"]])
        ownsMask = YES;
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"BatteryLid"];
    menu.autoenablesItems = NO;
    menu.delegate = self;
    inputLine = [menu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    inputLine.enabled = NO;
    inputLine.hidden = YES;
    summary = [menu addItemWithTitle:@"BatteryLid" action:nil keyEquivalent:@""];
    detail = [menu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    history = [menu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    history.hidden = YES;
    detail.enabled = history.enabled = summary.enabled = NO;
    [menu addItem:NSMenuItem.separatorItem];
    toggle = [menu addItemWithTitle:NSLocalizedString(@"action.pause", nil)
                             action:@selector(pause:)
                      keyEquivalent:@""];
    toggle.target = self;
    NSMenuItem *quit = [menu addItemWithTitle:NSLocalizedString(@"action.quit", nil)
                                       action:@selector(quit:)
                                keyEquivalent:@""];
    quit.target = self;
    item.menu = menu;

    notifications = IONotificationPortCreate(kIOMainPortDefault);
    if (notifications) {
        IONotificationPortSetDispatchQueue(notifications, dispatch_get_main_queue());
        IOServiceAddInterestNotification(notifications, domain, kIOGeneralInterest, message, NULL, &interest);
    }
    source = IOPSNotificationCreateRunLoopSource(powerChanged, NULL);
    if (source)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserver:self
                  selector:@selector(willSleep:)
                      name:NSWorkspaceWillSleepNotification
                    object:nil];
    [workspace addObserver:self selector:@selector(wake:) name:NSWorkspaceDidWakeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(update:)
                                               name:NSProcessInfoThermalStateDidChangeNotification
                                             object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(update:)
                                               name:NSApplicationDidChangeScreenParametersNotification
                                             object:nil];
    int sigs[] = {SIGTERM, SIGHUP, SIGINT};
    for (int i = 0; i < 3; ++i) {
        signal(sigs[i], SIG_IGN);
        signals[i] =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, sigs[i], 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(signals[i], ^{
            [NSApp terminate:nil];
        });
        dispatch_resume(signals[i]);
    }
    NSTimer *timer = [NSTimer timerWithTimeInterval:3
                                            repeats:YES
                                              block:^(NSTimer *t) {
                                                  refresh();
                                              }];
    timer.tolerance = 0.4;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    refresh();
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    updateInputLine(readState().supply);
}

- (void)menuWillOpen:(NSMenu *)menu {
    menuOpen = YES;
}

- (void)menuDidClose:(NSMenu *)menu {
    menuOpen = NO;
}

- (void)update:(NSNotification *)n {
    dispatch_async(dispatch_get_main_queue(), ^{
        refresh();
    });
}

- (void)willSleep:(NSNotification *)n {
    sleeping = YES;
    if (lastLid == 1)
        sleptDuringClosure = YES;
    releaseIdle();
}

- (void)wake:(NSNotification *)n {
    sleeping = NO;
    refresh();
}

- (void)pause:(id)sender {
    paused = !paused;
    refresh();
}

- (void)quit:(id)sender {
    [NSApp terminate:sender];
}

- (void)applicationWillTerminate:(NSNotification *)n {
    cleanup();
}
@end

// Exercise the policy without opening a power management connection.
static int test(void) {
    int tests = 0;
    for (Supply p = unknown; p <= adapter; p++)
        for (int pct = -1; pct <= 101; pct++)
            for (int lid = -1; lid <= 1; lid++)
                for (int disabled = 0; disabled <= 1; disabled++)
                    for (int temp = 0; temp < 2; temp++)
                        for (int enabled = 0; enabled < 2; enabled++) {
                            Sample s = {p, pct, lid, disabled, temp};
                            Decision d = policy(s, enabled);
                            if (d.idle && (!d.mask || lid != 1))
                                return 1;
                            if (p != battery || lid < 0 || pct <= 10 || pct > 100 || temp || disabled ||
                                !enabled) {
                                if (d.mask || d.idle)
                                    return 2;
                            } else if (!d.mask || d.idle != (lid == 1))
                                return 3;
                            ++tests;
                        }
    printf("policy: passed %d input combinations\n", tests);
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--self-test"))
            return test();
        if (argc > 1 && (argc != 2 || strcmp(argv[1], "--check"))) {
            fprintf(stderr, "Usage: BatteryLid [--check | --self-test]\n");
            return 64;
        }
        domain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
        if (!domain)
            return 3;
        if (argc == 2) {
            Sample s = readState();
            Decision d = policy(s, YES);
            printf("source=%s percent=%d lidClosed=%d globalSleepDisabled=%d hot=%d ext=%d plannedLidMask=%d "
                   "plannedIdleAssertion=%d\n",
                   s.supply == battery   ? "battery"
                   : s.supply == adapter ? "AC"
                                         : "unknown",
                   s.percent, s.lid, s.global, s.hot, externalDisplay(), d.mask, d.idle);
            if (s.supply == adapter) {
                BLPowerInput input = BLReadPowerInput();
                printf("powerInput=%s label=%s\n", BLPowerDescription(input).UTF8String,
                       BLPowerLabel(input).UTF8String);
            }
            IOObjectRelease(domain);
            return 0;
        }
        NSString *path = [@"~/Library/Caches/local.batterylid.app.lock" stringByExpandingTildeInPath];
        int fd = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0)
            return 4;
        if (flock(fd, LOCK_EX | LOCK_NB)) {
            fprintf(stderr, "BatteryLid is running or its lock is unavailable.\n");
            return 0;
        }

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) BatteryLid *delegate = [BatteryLid new];
        NSApp.delegate = delegate;
        [NSApp run];
        cleanup();
        close(fd);
    }
    return 0;
}
