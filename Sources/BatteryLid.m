// SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>
#import "PowerInput.h"
#import "MenuHeader.h"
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
static NSMenuItem *toggle, *timedPause, *history;
static BLMenuHeader *header;
static BOOL menuOpen;
static NSTimer *checkTimer, *inputTimer, *resumeTimer;
static NSDate *resumeAt;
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

// Read port topology only on demand. Power notifications can arrive in bursts,
// so they never trigger repeated port scans while the timer is running.
static void showInput(BLPowerInput input) {
    NSString *icon = input.kind == BLPowerDisplay ? @"display"
                   : input.kind == BLPowerMagSafe ? @"bolt.fill"
                   : input.kind == BLPowerUSB     ? @"cable.connector"
                                                  : @"powerplug";
    NSString *watts = BLPowerWattsLabel(input);
    [header showSource:BLPowerSourceLabel(input) symbol:icon
                detail:watts.length ? watts : NSLocalizedString(@"input.unavailable", nil)];
    header.toolTip = NSLocalizedString(@"input.help", nil);
}

static void monitorInput(BOOL visibleOnAC) {
    if (!visibleOnAC) {
        [inputTimer invalidate];
        inputTimer = nil;
    } else if (!inputTimer) {
        showInput(BLReadPowerInput());
        inputTimer = [NSTimer timerWithTimeInterval:3 repeats:YES block:^(NSTimer *t) {
            showInput(BLReadPowerInput());
        }];
        inputTimer.tolerance = 0.4;
        [NSRunLoop.mainRunLoop addTimer:inputTimer forMode:NSRunLoopCommonModes];
    }
}

static NSString *updateMenu(Sample s, Decision plan, IOReturn r) {
    NSString *text;
    if (s.global == 1)
        text = NSLocalizedString(@"state.disabled", nil);
    else if (r != kIOReturnSuccess)
        text = NSLocalizedString(@"state.failed", nil);
    else if (paused && resumeAt)
        text = [NSString stringWithFormat:NSLocalizedString(@"state.until", nil),
                [NSDateFormatter localizedStringFromDate:resumeAt dateStyle:NSDateFormatterNoStyle
                                                timeStyle:NSDateFormatterShortStyle]];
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
    else if (s.lid == 1)
        text = NSLocalizedString(@"state.closed", nil);
    else
        text = NSLocalizedString(@"state.open", nil);

    BOOL warning = r != kIOReturnSuccess || s.global == 1;
    NSString *symbol = warning ? @"exclamationmark.triangle" : paused ? @"pause.circle"
                       : plan.mask ? @"laptopcomputer" : @"moon";
    NSColor *tint = warning ? NSColor.systemRedColor : paused ? NSColor.systemOrangeColor
                    : plan.mask ? NSColor.systemGreenColor : NSColor.systemIndigoColor;
    [header showStatus:text symbol:symbol tint:tint percent:s.percent];
    if (s.supply != adapter) {
        NSString *rule = [NSString stringWithFormat:NSLocalizedString(@"battery.cutoff", nil), cutoff];
        NSString *batteryIcon = s.percent < 0 || s.percent > 100 ? @"questionmark.circle"
                              : s.percent <= cutoff ? @"battery.0percent"
                              : s.percent < 38 ? @"battery.25percent"
                              : s.percent < 63 ? @"battery.50percent"
                              : s.percent < 88 ? @"battery.75percent" : @"battery.100percent";
        [header showSource:NSLocalizedString(s.supply == battery ? @"input.battery" : @"input.unknown", nil)
                     symbol:s.supply == battery ? batteryIcon : @"questionmark.circle"
                     detail:rule];
        header.toolTip = nil;
    }
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"BatteryLid"];
    img.template = YES;
    item.button.image = img;
    item.button.title = img ? @"" : @"BatteryLid";
    item.button.toolTip = [@"BatteryLid · " stringByAppendingString:text];
    toggle.title = paused ? NSLocalizedString(@"action.resume", nil) : NSLocalizedString(@"action.pause", nil);
    toggle.image = [NSImage imageWithSystemSymbolName:paused ? @"play" : @"pause" accessibilityDescription:nil];
    timedPause.hidden = paused;
    return text;
}

static BOOL saveStatus(Sample s, IOReturn r, NSString *text) {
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
    return [data writeToFile:statusFile.stringByExpandingTildeInPath atomically:YES];
}

static void refresh(void);

// Keep the short watchdog whenever we are protecting the lid, or a missed
// event could leave the Mac awake. On AC, respond to events and check rarely.
static NSTimeInterval checkInterval(Sample s, IOReturn r, BOOL listening, BOOL isPaused) {
    if (!listening || r != kIOReturnSuccess || s.lid < 0 || s.supply == unknown ||
        s.percent < 0 || s.percent > 100 || (s.supply == battery && !isPaused))
        return 3;
    return 60;
}

static void scheduleChecks(NSTimeInterval seconds) {
    if (checkTimer && checkTimer.timeInterval == seconds)
        return;
    [checkTimer invalidate];
    checkTimer = nil;
    if (seconds > 0) {
        checkTimer = [NSTimer timerWithTimeInterval:seconds repeats:YES block:^(NSTimer *t) { refresh(); }];
        checkTimer.tolerance = seconds == 3 ? 0.4 : 6;
        [NSRunLoop.mainRunLoop addTimer:checkTimer forMode:NSRunLoopCommonModes];
    }
}

// No countdown timer or scheduled system wake. Reconcile an elapsed pause
// on the first event after sleep as well as on the one-shot timer.
static void setPause(BOOL enabled, NSDate *until) {
    [resumeTimer invalidate];
    resumeTimer = nil;
    paused = enabled;
    resumeAt = enabled ? until : nil;
    if (resumeAt) {
        resumeTimer = [[NSTimer alloc] initWithFireDate:resumeAt interval:0 repeats:NO block:^(NSTimer *t) {
            refresh();
        }];
        [NSRunLoop.mainRunLoop addTimer:resumeTimer forMode:NSRunLoopCommonModes];
    }
}

static void expirePause(void) {
    if (resumeAt && resumeAt.timeIntervalSinceNow <= 0)
        setPause(NO, nil);
}

// Arm the lid-specific switch while open. Waiting for closure can lose a race
// with the system sleep transition. Idle sleep only needs a hold once closed.
static void refresh(void) {
    if (stopping || sleeping)
        return;
    expirePause();
    Sample s = readState();
    Decision plan = policy(s, !paused);
    IOReturn r = kIOReturnSuccess;
    if (plan.mask) {
        // Reapply because powerd may rewrite this volatile bit on a power/display change.
        r = lidOnly(YES);
        if (r == kIOReturnSuccess)
            ownsMask = YES;
    }
    if (plan.idle && r == kIOReturnSuccess) {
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
    scheduleChecks(checkInterval(s, r, source && interest, paused));
    monitorInput(menuOpen && s.supply == adapter);

    // The shared lid bit must still be reasserted above even when our
    // presentation is unchanged. Avoid redrawing or serializing each tick.
    static Sample previous;
    static BOOL presented, wasPaused;
    static IOReturn previousResult;
    if (presented && previous.supply == s.supply && previous.percent == s.percent &&
        previous.lid == s.lid && previous.global == s.global && previous.hot == s.hot &&
        wasPaused == paused && previousResult == r)
        return;
    previous = s;
    wasPaused = paused;
    previousResult = r;
    NSString *text = updateMenu(s, plan, r);
    presented = saveStatus(s, r, text);
}

static void cleanup(void) {
    if (stopping)
        return;
    stopping = YES;
    scheduleChecks(0);
    monitorInput(NO);
    [resumeTimer invalidate];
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
- (NSMenu *)buildMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"BatteryLid"];
    menu.autoenablesItems = NO;
    menu.delegate = self;
    header = [BLMenuHeader new];
    NSMenuItem *status = [menu addItemWithTitle:@"BatteryLid" action:nil keyEquivalent:@""];
    status.view = header;
    history = [menu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    history.enabled = NO;
    history.hidden = YES;
    [menu addItem:NSMenuItem.separatorItem];
    timedPause = [menu addItemWithTitle:NSLocalizedString(@"action.timed", nil)
                                 action:@selector(pauseBriefly:) keyEquivalent:@""];
    timedPause.target = self;
    timedPause.image = [NSImage imageWithSystemSymbolName:@"clock" accessibilityDescription:nil];
    toggle = [menu addItemWithTitle:NSLocalizedString(@"action.pause", nil)
                             action:@selector(pause:) keyEquivalent:@""];
    toggle.target = self;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [menu addItemWithTitle:NSLocalizedString(@"action.quit", nil)
                                       action:@selector(quit:) keyEquivalent:@""];
    quit.target = self;
    quit.image = [NSImage imageWithSystemSymbolName:@"power" accessibilityDescription:nil];
    return menu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    // The volatile lid flag can outlive a crash. Reconcile it on a launchd restart.
    thisBoot = bootTime();
    NSData *old = [NSData dataWithContentsOfFile:statusFile.stringByExpandingTildeInPath];
    id prior = old ? [NSJSONSerialization JSONObjectWithData:old options:0 error:nil] : nil;
    if ([prior isKindOfClass:NSDictionary.class] && thisBoot > 0 &&
        [@(thisBoot) isEqual:prior[@"bootTime"]] && [@YES isEqual:prior[@"lidMaskRequested"]])
        ownsMask = YES;
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.menu = [self buildMenu];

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
    refresh();
}

- (void)menuWillOpen:(NSMenu *)menu {
    menuOpen = YES;
    refresh();
}

- (void)menuDidClose:(NSMenu *)menu {
    menuOpen = NO;
    monitorInput(NO);
}

- (void)update:(NSNotification *)n {
    dispatch_async(dispatch_get_main_queue(), ^{
        refresh();
    });
}

- (void)willSleep:(NSNotification *)n {
    sleeping = YES;
    scheduleChecks(0);
    monitorInput(NO);
    if (lastLid == 1)
        sleptDuringClosure = YES;
    releaseIdle();
}

- (void)wake:(NSNotification *)n {
    sleeping = NO;
    refresh();
}

- (void)pause:(id)sender {
    setPause(!paused, nil);
    refresh();
}

- (void)pauseBriefly:(id)sender {
    setPause(YES, [NSDate dateWithTimeIntervalSinceNow:30 * 60]);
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
    Sample ac = {adapter, 80, 0, 0, NO}, portable = {battery, 80, 0, 0, NO};
    if (checkInterval(ac, 0, YES, NO) != 60 || checkInterval(portable, 0, YES, YES) != 60 ||
        checkInterval(portable, 0, YES, NO) != 3 || checkInterval(ac, 0, NO, NO) != 3 ||
        checkInterval(ac, kIOReturnError, YES, NO) != 3)
        return 4;
    ac.supply = unknown;
    if (checkInterval(ac, 0, YES, NO) != 3)
        return 5;
    setPause(YES, [NSDate dateWithTimeIntervalSinceNow:1800]);
    expirePause();
    if (!paused || !resumeTimer.valid)
        return 6;
    NSTimer *pending = resumeTimer;
    setPause(NO, nil);
    if (paused || pending.valid || resumeTimer || resumeAt)
        return 7;
    setPause(YES, [NSDate dateWithTimeIntervalSinceNow:-1]);
    expirePause();
    if (paused || resumeTimer || resumeAt)
        return 8;
    setPause(YES, nil);
    expirePause();
    if (!paused || resumeTimer)
        return 9;
    setPause(NO, nil);
    printf("policy: passed %d input combinations, adaptive timer and pause checks\n", tests);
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
