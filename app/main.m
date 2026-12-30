// Trackpad Gestures: menu bar app. Reads raw touches through Apple's private MultitouchSupport framework.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#include <dlfcn.h>
#include "gesture.h"
#include "update.h"
#include "extras.h"

typedef struct { float x, y, vx, vy; } MTVec;
typedef struct {
    int32_t frame; double time; int32_t identifier, state, fingerID, handID;
    MTVec norm; float size; int32_t u1; float angle, major, minor;
    MTVec absolute; int32_t u2, u3; float density;
} MTTouch;
_Static_assert(sizeof(MTTouch) == 96, "unexpected touch layout");
typedef void *MTDevice;
typedef int (*MTCallback)(MTDevice, MTTouch *, int, double, int);

static CFArrayRef (*mtCreateList)(void);
static void (*mtRegister)(MTDevice, MTCallback);
static void (*mtUnregister)(MTDevice, MTCallback);
static void (*mtStart)(MTDevice, int);
static void (*mtStop)(MTDevice);
static void (*mtFamily)(MTDevice, int *);

#define MAX_DEVICES 8
enum { D_WAIT, D_READY, D_DRAWING, D_DONE };    // drawing panel: wait for a lift, ready, drawing, finished
typedef struct { MTDevice dev; Engine engine; CGPoint cursor; } Pad;
static Pad pads[MAX_DEVICES];
static int padCount;
static Config cfgs[2];                       // swapped as a whole, so touches never see half a change
static Config *volatile cfg = &cfgs[0];
static volatile int enabled, recording;

// Shows a drawing. In the drawing panel you can also draw in it by clicking and dragging.
@interface DrawView : NSView
@property (strong) NSMutableArray *points;   // NSValue points, trackpad heights, y up
@property BOOL live, noMouse;
@property (copy) void (^finished)(void);
@end
@implementation DrawView
- (void)drawRect:(NSRect)dirty {
    NSRect b = NSInsetRect(self.bounds, 1, 1);
    NSBezierPath *box = [NSBezierPath bezierPathWithRoundedRect:b xRadius:10 yRadius:10];
    [[NSColor textBackgroundColor] set]; [box fill];
    [[NSColor gridColor] set]; [box stroke];
    NSUInteger n = self.points.count;
    if (n < 2) return;
    CGFloat scale, ox, oy;
    if (self.live) { scale = b.size.height; ox = b.origin.x; oy = b.origin.y; }
    else {                                   // saved drawings are centred with their longest side = 1
        scale = fmin(b.size.width, b.size.height) * 0.62;
        CGFloat x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
        for (NSValue *v in self.points) {
            NSPoint p = v.pointValue;
            x0 = fmin(x0, p.x); x1 = fmax(x1, p.x); y0 = fmin(y0, p.y); y1 = fmax(y1, p.y);
        }
        ox = NSMidX(b) - (x0 + x1) / 2 * scale; oy = NSMidY(b) - (y0 + y1) / 2 * scale;
    }
    NSBezierPath *line = [NSBezierPath bezierPath];
    for (NSUInteger i = 0; i < n; i++) {
        NSPoint p = [self.points[i] pointValue];
        p = NSMakePoint(ox + p.x * scale, oy + p.y * scale);
        if (i) [line lineToPoint:p]; else [line moveToPoint:p];
    }
    line.lineWidth = self.live ? 6 : 4;
    line.lineCapStyle = NSLineCapStyleRound; line.lineJoinStyle = NSLineJoinStyleRound;
    [[NSColor controlAccentColor] set];
    [line stroke];
}
- (Pt)at:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    return (Pt){ p.x / self.bounds.size.height, p.y / self.bounds.size.height };
}
- (void)add:(Pt)p {
    [self.points addObject:[NSValue valueWithPoint:NSMakePoint(p.x, p.y)]];
    [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)e { if (self.live && !self.noMouse) { [self.points removeAllObjects]; [self add:[self at:e]]; } }
- (void)mouseDragged:(NSEvent *)e { if (self.live && !self.noMouse) [self add:[self at:e]]; }
- (void)mouseUp:(NSEvent *)e { if (self.live && !self.noMouse && self.finished) self.finished(); }
@end

// The trackpad picture behind the nine tap menus.
@interface PadView : NSView
@end
@implementation PadView
- (void)drawRect:(NSRect)dirty {
    NSRect b = NSInsetRect(self.bounds, 1, 1);
    NSBezierPath *box = [NSBezierPath bezierPathWithRoundedRect:b xRadius:14 yRadius:14];
    [[NSColor textBackgroundColor] set]; [box fill];
    [[NSColor gridColor] set]; [box stroke];
    for (int i = 1; i < 3; i++) {
        CGFloat x = b.origin.x + b.size.width * i / 3, y = b.origin.y + b.size.height * i / 3;
        [NSBezierPath strokeLineFromPoint:NSMakePoint(x, NSMinY(b)) toPoint:NSMakePoint(x, NSMaxY(b))];
        [NSBezierPath strokeLineFromPoint:NSMakePoint(NSMinX(b), y) toPoint:NSMakePoint(NSMaxX(b), y)];
    }
}
@end

@interface App : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property (strong) NSStatusItem *item;
@property (strong) NSWindow *window;
@property (strong) NSTextField *lastLabel;
@property (strong) NSTabView *tabs;
@property (strong) NSView *page;            // where label: puts new text
@property (strong) NSPanel *drawPanel;
@property (strong) DrawView *drawView;
@property (strong) NSTextField *drawText;
@property (strong) NSButton *drawSave;
@property int drawSlot;
@property int drawState;
@property (copy) NSString *last;
@property (strong) NSDictionary *latest;    // set when the website has a newer version
@property (strong) NSButton *updateButton;
@property BOOL updating;
- (void)perform:(Gesture)g;
- (void)recordPoint:(Pt)p fingers:(int)n;
@end
static App *app;

static void postMediaKey(int key) {
    for (int up = 0; up < 2; up++) {
        int state = up ? 0xB : 0xA;
        NSEvent *ev = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
            modifierFlags:(NSEventModifierFlags)(state << 8) timestamp:0 windowNumber:0 context:nil
            subtype:8 data1:(key << 16) | (state << 8) data2:-1];
        CGEventPost(kCGHIDEventTap, ev.CGEvent);
    }
}

static void postKey(int code, unsigned long long flags) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef ev = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)code, down);
        CGEventSetFlags(ev, (CGEventFlags)flags);
        CGEventPost(kCGHIDEventTap, ev);
        CFRelease(ev);
    }
}

// Sets the built-in screen directly, one sixteenth at a time like the keys. Other screens get the key press.
static int (*dsGet)(CGDirectDisplayID, float *);
static int (*dsSet)(CGDirectDisplayID, float);
static double stepBrightness(BOOL up) {      // returns the new level, or -1 when only a key was pressed
    static BOOL loaded;
    if (!loaded) {
        loaded = YES;
        void *h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
        if (h) {
            dsGet = (int (*)(CGDirectDisplayID, float *))dlsym(h, "DisplayServicesGetBrightness");
            dsSet = (int (*)(CGDirectDisplayID, float))dlsym(h, "DisplayServicesSetBrightness");
        }
    }
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGGetActiveDisplayList(16, ids, &n);
    for (uint32_t i = 0; i < n; i++) {
        float now = 0;
        if (!CGDisplayIsBuiltin(ids[i]) || !dsGet || !dsSet || dsGet(ids[i], &now)) continue;
        float next = fminf(1, fmaxf(0.02f, now + (up ? 0.0625f : -0.0625f)));   // never fully black
        if (dsSet(ids[i], next) == 0) return next;
    }
    postMediaKey(up ? 2 : 3);
    return -1;
}

#define CMD   kCGEventFlagMaskCommand
#define SHIFT kCGEventFlagMaskShift
#define CTRL  kCGEventFlagMaskControl

// What a tap or circle can do: { saved name, label }.
static NSArray *tapActions(void) {
    return @[ @[@"none", @"Do nothing"], @[@"play", @"Play / pause"], @[@"next", @"Next song"],
        @[@"prev", @"Previous song"], @[@"mute", @"Mute / unmute"],
        @[@"shot", @"Screenshot: full screen"], @[@"shotarea", @"Screenshot: select an area"],
        @[@"shottool", @"Screenshot and recording tool"], @[@"mission", @"Mission Control"],
        @[@"lock", @"Lock screen"], @[@"winleft", @"Window: left half"], @[@"winright", @"Window: right half"],
        @[@"winfull", @"Window: fill the screen"], @[@"copy", @"Copy"], @[@"paste", @"Paste"] ];
}
static NSArray *slideActions(void) {
    return @[ @[@"none", @"Do nothing"], @[@"volume", @"Volume"], @[@"brightness", @"Screen brightness"] ];
}
static NSString *labelFor(NSString *action) {
    if ([action hasPrefix:@"app:"])
        return [@"Open " stringByAppendingString:
            [[[action substringFromIndex:4] lastPathComponent] stringByDeletingPathExtension]];
    if ([action hasPrefix:@"key:"])
        return [@"Press " stringByAppendingString:
            [[action componentsSeparatedByString:@"\t"] lastObject]];
    if ([action hasPrefix:@"site:"]) {
        NSString *h = [[NSURL URLWithString:[action substringFromIndex:5]] host];
        return [@"Open " stringByAppendingString:h ? h : @"website"];
    }
    if ([action hasPrefix:@"cut:"]) return [@"Run " stringByAppendingString:[action substringFromIndex:4]];
    for (NSArray *a in tapActions()) if ([a[0] isEqualToString:action]) return a[1];
    return action;
}

static void openApp(NSString *path) {
    [NSTask launchedTaskWithLaunchPath:@"/usr/bin/open" arguments:@[ path ]];
}

static void runAction(NSString *a) {
    if ([a hasPrefix:@"app:"]) openApp([a substringFromIndex:4]);
    else if ([a hasPrefix:@"key:"]) {       // key:<code>:<flags><tab><label>
        NSArray *p = [[[a componentsSeparatedByString:@"\t"] firstObject] componentsSeparatedByString:@":"];
        if (p.count == 3) postKey([p[1] intValue], (unsigned long long)[p[2] longLongValue]);
    }
    else if ([a hasPrefix:@"site:"]) [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:[a substringFromIndex:5]]];
    else if ([a hasPrefix:@"cut:"])
        [NSTask launchedTaskWithLaunchPath:@"/usr/bin/shortcuts" arguments:@[ @"run", [a substringFromIndex:4] ]];
    else if ([a isEqualToString:@"winleft"])  snapWindow(0, 0.5);
    else if ([a isEqualToString:@"winright"]) snapWindow(0.5, 0.5);
    else if ([a isEqualToString:@"winfull"])  snapWindow(0, 1);
    else if ([a isEqualToString:@"copy"])     postKey(8, CMD);
    else if ([a isEqualToString:@"paste"])    postKey(9, CMD);
    else if ([a isEqualToString:@"play"])     postMediaKey(16);
    else if ([a isEqualToString:@"next"])     postMediaKey(17);
    else if ([a isEqualToString:@"prev"])     postMediaKey(18);
    else if ([a isEqualToString:@"mute"])     postMediaKey(7);
    else if ([a isEqualToString:@"shot"])     postKey(20, CMD | SHIFT);
    else if ([a isEqualToString:@"shotarea"]) postKey(21, CMD | SHIFT);
    else if ([a isEqualToString:@"shottool"]) postKey(23, CMD | SHIFT);
    else if ([a isEqualToString:@"lock"])     postKey(12, CMD | CTRL);
    else if ([a isEqualToString:@"mission"])  openApp(@"/System/Applications/Mission Control.app");
}

static void onGesture(Gesture g, void *ctx) {
    Pad *p = ctx;
    if (g == G_EDGE_BEGIN) {
        CGEventRef ev = CGEventCreate(NULL);
        p->cursor = CGEventGetLocation(ev);
        CFRelease(ev);
    } else if (g == G_EDGE_HOLD) {          // keep the pointer still while sliding
        if (enabled) CGWarpMouseCursorPosition(p->cursor);
    } else if (g == G_EDGE_END) {
        if (enabled) CGAssociateMouseAndMouseCursorPosition(true);
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ [app perform:g]; });
    }
}

static int onTouches(MTDevice dev, MTTouch *t, int n, double time, int frame) {
    for (int i = 0; i < padCount; i++) {
        if (pads[i].dev != dev) continue;
        Pt f[16]; int k = 0;
        for (int j = 0; j < n && k < 16; j++)
            if (t[j].state == 3 || t[j].state == 4)      // finger is on the surface
                f[k++] = (Pt){ t[j].norm.x, t[j].norm.y };
        if (recording) {                     // the drawing panel is open: show the touches instead
            Pt c = { 0, 0 };
            for (int j = 0; j < k; j++) { c.x += f[j].x * PAD_ASPECT / k; c.y += f[j].y / k; }
            int fingers = k;
            dispatch_async(dispatch_get_main_queue(), ^{ [app recordPoint:c fingers:fingers]; });
            pads[i].engine.active = 0;
            return 0;
        }
        engineFeed(&pads[i].engine, f, k, time, cfg, onGesture, &pads[i]);
    }
    return 0;
}

static void loadFramework(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (!h) return;
    mtCreateList = (CFArrayRef (*)(void))dlsym(h, "MTDeviceCreateList");
    mtRegister   = (void (*)(MTDevice, MTCallback))dlsym(h, "MTRegisterContactFrameCallback");
    mtUnregister = (void (*)(MTDevice, MTCallback))dlsym(h, "MTUnregisterContactFrameCallback");
    mtStart      = (void (*)(MTDevice, int))dlsym(h, "MTDeviceStart");
    mtStop       = (void (*)(MTDevice))dlsym(h, "MTDeviceStop");
    mtFamily     = (void (*)(MTDevice, int *))dlsym(h, "MTDeviceGetFamilyID");
}

static void connectPads(void) {
    if (!mtCreateList || !mtRegister || !mtUnregister || !mtStart || !mtStop) return;
    for (int i = 0; i < padCount; i++) { mtUnregister(pads[i].dev, onTouches); mtStop(pads[i].dev); }
    padCount = 0;
    CFArrayRef list = mtCreateList();       // deliberately kept: the devices must stay alive
    if (!list) return;
    for (CFIndex i = 0; i < CFArrayGetCount(list) && padCount < MAX_DEVICES; i++) {
        MTDevice d = (MTDevice)CFArrayGetValueAtIndex(list, i);
        int family = 0;
        if (mtFamily) mtFamily(d, &family);
        if (family == 112 || family == 113) continue;    // Magic Mouse
        memset(&pads[padCount], 0, sizeof(Pad));
        pads[padCount++].dev = d;
        mtRegister(d, onTouches);
        mtStart(d, 0);
    }
}

@implementation App
- (NSString *)agentPath {
    return [NSHomeDirectory() stringByAppendingPathComponent:
        @"Library/LaunchAgents/local.trackpad-gestures.plist"];
}
- (NSDictionary *)defaults {
    return @{ @"enabled": @YES, @"slideRight": @"volume", @"slideLeft": @"none",
        @"zone0": @"prev", @"zone1": @"play", @"zone2": @"next",
        @"zone3": @"prev", @"zone4": @"play", @"zone5": @"next",
        @"zone6": @"prev", @"zone7": @"play", @"zone8": @"next", @"extra": @"none",
        @"draw0": @"shot", @"draw1": @"none", @"draw2": @"none", @"draw3": @"none",
        @"slideFingers": @1, @"tapFingers": @3, @"extraFingers": @4, @"shapeFingers": @2,
        @"messages": @YES, @"clicks": @YES, @"pausedApps": @[],
        @"speed": @6, @"edgeWidth": @8, @"tapTime": @35, @"circleMin": @18 };
}
- (void)importOldSettings {                 // keep the choices made in earlier versions
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d boolForKey:@"version3"]) return;
    NSDictionary *old = [d persistentDomainForName:[[NSBundle mainBundle] bundleIdentifier]];
    NSDictionary *columns = @{ @"tapLeft": @0, @"tapCentre": @1, @"tapRight": @2 };
    for (NSString *k in columns) if (old[k])
        for (int row = 0; row < 3; row++)
            [d setObject:old[k] forKey:[NSString stringWithFormat:@"zone%d", row * 3 + [columns[k] intValue]]];
    if (old[@"tapFour"]) [d setObject:old[@"tapFour"] forKey:@"extra"];
    if (old[@"circleCW"]) [d setObject:old[@"circleCW"] forKey:@"draw0"];
    [d setBool:YES forKey:@"version3"];
}
- (Shape)shapeAt:(int)i {
    Shape s;
    memset(&s, 0, sizeof s);
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:[NSString stringWithFormat:@"shape%d", i]];
    if (a.count == SHAPE_PTS * 2) {
        Pt p[SHAPE_PTS];
        for (int k = 0; k < SHAPE_PTS; k++) p[k] = (Pt){ [a[k * 2] doubleValue], [a[k * 2 + 1] doubleValue] };
        makeShape(p, SHAPE_PTS, &s);
    } else if (i == 0) circleShape(&s);
    return s;
}
// Paused apps are saved as "bundle id<tab>name".
- (BOOL)pausedIn:(NSString *)bundle {
    for (NSString *p in [[NSUserDefaults standardUserDefaults] arrayForKey:@"pausedApps"])
        if (bundle && [[[p componentsSeparatedByString:@"\t"] firstObject] isEqualToString:bundle]) return YES;
    return NO;
}
- (void)pause:(BOOL)on bundle:(NSString *)bundle name:(NSString *)name {
    if (!bundle) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *p in [d arrayForKey:@"pausedApps"])
        if (![[[p componentsSeparatedByString:@"\t"] firstObject] isEqualToString:bundle]) [a addObject:p];
    if (on) [a addObject:[NSString stringWithFormat:@"%@\t%@", bundle, name ? name : bundle]];
    [d setObject:a forKey:@"pausedApps"];
    [self readSettings];
}
- (void)switchedApp:(NSNotification *)n {
    enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"enabled"]
        && ![self pausedIn:[[NSWorkspace sharedWorkspace] frontmostApplication].bundleIdentifier];
}
- (void)readSettings {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    enabled = [d boolForKey:@"enabled"] && ![self pausedIn:[[NSWorkspace sharedWorkspace] frontmostApplication].bundleIdentifier];
    Config *c = cfg == &cfgs[0] ? &cfgs[1] : &cfgs[0];
    c->rightEdge = ![[d stringForKey:@"slideRight"] isEqualToString:@"none"];
    c->leftEdge  = ![[d stringForKey:@"slideLeft"] isEqualToString:@"none"];
    c->slideFingers = (int)[d integerForKey:@"slideFingers"];
    int taps = (int)[d integerForKey:@"tapFingers"];      // 101 = one finger, double-tap
    c->tapDouble    = taps == 101;
    c->tapFingers   = taps == 101 ? 1 : taps;
    c->shapeFingers = (int)[d integerForKey:@"shapeFingers"];
    c->extraFingers = [[d stringForKey:@"extra"] isEqualToString:@"none"] ? -1 : (int)[d integerForKey:@"extraFingers"];
    c->slideStep = 0.11 - 0.01 * fmin(10, fmax(1, [d doubleForKey:@"speed"]));
    c->edgeWidth = [d doubleForKey:@"edgeWidth"] / 100;
    c->tapTime   = [d doubleForKey:@"tapTime"] / 100;
    c->shapeMin  = [d doubleForKey:@"circleMin"] / 100;
    for (int i = 0; i < SHAPES; i++) {
        c->shape[i] = [self shapeAt:i];
        if ([[d stringForKey:[NSString stringWithFormat:@"draw%d", i]] isEqualToString:@"none"]) c->shape[i].used = 0;
    }
    cfg = c;
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [[NSUserDefaults standardUserDefaults] registerDefaults:[self defaults]];
    if (offerMove()) return;
    for (NSRunningApplication *r in [NSRunningApplication runningApplicationsWithBundleIdentifier:[[NSBundle mainBundle] bundleIdentifier]])
        if (r.processIdentifier != [[NSProcessInfo processInfo] processIdentifier]) [r terminate];
    [self importOldSettings];
    [self readSettings];
    if ([[NSFileManager defaultManager] fileExistsAtPath:[self agentPath]]) [self writeAgent];   // the app may have moved
    self.last = @"none yet";
    self.item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    self.item.button.title = @"◉";
    NSMenu *menu = [[NSMenu alloc] init];
    menu.delegate = self;
    self.item.menu = menu;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (!AXIsProcessTrusted() && ![d boolForKey:@"signedReset"]) {   // clear the entry left by copies built with the old script
        runTool(@"/usr/bin/tccutil", @[ @"reset", @"Accessibility", [[NSBundle mainBundle] bundleIdentifier] ]);
        [d setBool:YES forKey:@"signedReset"];
    }
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)
        @{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES });
    loadFramework();
    connectPads();
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(woke:)
        name:NSWorkspaceDidWakeNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(switchedApp:)
        name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [self lookForUpdate:NO];
    [NSTimer scheduledTimerWithTimeInterval:6 * 3600 target:self selector:@selector(timedLook:) userInfo:nil repeats:YES];
    NSString *now = infoValue(@"CFBundleShortVersionString"), *before = [d stringForKey:@"installing"];
    if (before) {
        [d removeObjectForKey:@"installing"];
        if ([before isEqualToString:now]) tell([@"Updated to version " stringByAppendingString:now], [d stringForKey:@"installingNotes"]);
    } else if (![d boolForKey:@"welcomed"]) [self showSettings:nil];      // first time: show where everything is
    [d setBool:YES forKey:@"welcomed"];
}
// ---- Updates ----
- (void)timedLook:(NSTimer *)t { [self lookForUpdate:NO]; }
- (NSString *)updateTitle {
    if (self.updating) return @"Updating…";
    return self.latest ? [@"Update to " stringByAppendingString:self.latest[@"version"]] : @"Check for updates";
}
- (void)showUpdate {
    self.item.button.title = self.latest ? @"◉ ↑" : @"◉";
    self.updateButton.title = [self updateTitle];
    [self.updateButton setEnabled:!self.updating];
}
- (void)lookForUpdate:(BOOL)asked {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSDictionary *j = latestVersion();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.updating) return;
            if (j) self.latest = isNewer(j[@"version"]) ? j : nil;
            [self showUpdate];
            if (!asked) return;
            if (!j) tell(@"Could not check for updates", @"Check your internet connection and try again.");
            else if (self.latest) [self update:nil];
            else tell(@"You have the latest version", [@"Version " stringByAppendingString:infoValue(@"CFBundleShortVersionString")]);
        });
    });
}
- (void)update:(id)sender {                 // the one button: finds, downloads, replaces and reopens
    if (self.updating) return;
    if (!self.latest) { [self lookForUpdate:YES]; return; }
    NSDictionary *j = self.latest;
    self.updating = YES;
    [self showUpdate];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *problem = installVersion(j);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.updating = NO;
            [self showUpdate];
            if (problem) { tell(@"The update was not installed", problem); return; }
            NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
            [d setObject:j[@"version"] forKey:@"installing"];
            [d setObject:[j[@"notes"] isKindOfClass:[NSString class]] ? j[@"notes"] : @"" forKey:@"installingNotes"];
            reopenAndQuit([[NSBundle mainBundle] bundlePath]);
        });
    });
}
- (void)woke:(NSNotification *)n {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(),
        ^{ connectPads(); });
}
- (void)perform:(Gesture)g {
    if (!enabled) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (g <= G_LEFT_DOWN) {
        BOOL left = g >= G_LEFT_UP, up = g == G_RIGHT_UP || g == G_LEFT_UP;
        NSString *a = [d stringForKey:left ? @"slideLeft" : @"slideRight"];
        if ([a isEqualToString:@"volume"]) postMediaKey(up ? 0 : 1);
        else if ([a isEqualToString:@"brightness"]) {
            double level = stepBrightness(up);
            if (level >= 0) showHud(@"Brightness", level);
        }
        else return;
        click();
        self.last = [NSString stringWithFormat:@"%@ edge slide %@ → %@", left ? @"left" : @"right",
            up ? @"up" : @"down", a];
    } else {
        NSString *key, *name;
        if (g < G_EXTRA) {
            NSArray *names = @[ @"top left", @"top centre", @"top right", @"middle left", @"centre",
                @"middle right", @"bottom left", @"bottom centre", @"bottom right" ];
            key = [NSString stringWithFormat:@"zone%d", (int)(g - G_ZONE)];
            name = [@"tap " stringByAppendingString:names[g - G_ZONE]];
        } else if (g == G_EXTRA) { key = @"extra"; name = @"extra tap"; }
        else {
            key = [NSString stringWithFormat:@"draw%d", (int)(g - G_SHAPE)];
            name = [NSString stringWithFormat:@"drawing %d", (int)(g - G_SHAPE) + 1];
        }
        NSString *a = [d stringForKey:key];
        if (![a isEqualToString:@"none"]) {
            click();
            // no message for screenshots (it would be in the picture) or for locking (nobody would see it)
            if (![a hasPrefix:@"shot"] && ![a isEqualToString:@"lock"]) showHud(labelFor(a), -1);
        }
        runAction(a);
        self.last = [NSString stringWithFormat:@"%@ → %@", name, labelFor(a)];
    }
    self.lastLabel.stringValue = [@"Last gesture: " stringByAppendingString:self.last];
}

// ---- Settings window ----
- (NSTextField *)label:(NSString *)s frame:(NSRect)f bold:(BOOL)bold {
    NSTextField *t = [[NSTextField alloc] initWithFrame:f];
    t.stringValue = s;
    [t setEditable:NO]; [t setSelectable:NO]; [t setBordered:NO]; [t setDrawsBackground:NO];
    t.font = bold ? [NSFont boldSystemFontOfSize:13] : [NSFont systemFontOfSize:13];
    [self.page addSubview:t];
    return t;
}
- (void)fillPopup:(NSPopUpButton *)p {
    NSString *key = p.identifier;
    NSString *now = [[NSUserDefaults standardUserDefaults] stringForKey:key];
    BOOL slide = [key hasPrefix:@"slide"];
    NSMutableArray *all = [(slide ? slideActions() : tapActions()) mutableCopy];
    if ([now hasPrefix:@"app:"] || [now hasPrefix:@"key:"] || [now hasPrefix:@"site:"] || [now hasPrefix:@"cut:"]) [all addObject:@[ now, labelFor(now) ]];
    if (!slide) {
        [all addObject:@[ @"pickapp", @"Open an app…" ]];
        [all addObject:@[ @"picksite", @"Open a website…" ]];
        [all addObject:@[ @"pickcut", @"Run a Shortcut…" ]];
        [all addObject:@[ @"pickkey", @"Press keys…" ]];
    }
    [p removeAllItems];
    for (NSArray *a in all) {
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:a[1] action:NULL keyEquivalent:@""];
        i.representedObject = a[0];
        [p.menu addItem:i];
        if ([a[0] isEqualToString:now]) [p selectItem:i];
    }
}
- (void)picked:(NSPopUpButton *)p {
    NSString *a = p.selectedItem.representedObject;
    if ([a isEqualToString:@"pickapp"]) a = [self chooseApp];
    else if ([a isEqualToString:@"picksite"]) a = chooseSite();
    else if ([a isEqualToString:@"pickcut"]) a = chooseShortcut();
    else if ([a isEqualToString:@"pickkey"]) a = [self recordShortcut];
    if (a) [[NSUserDefaults standardUserDefaults] setObject:a forKey:p.identifier];
    [self fillPopup:p];
    [self readSettings];
}
- (NSString *)chooseApp {
    NSOpenPanel *o = [NSOpenPanel openPanel];
    o.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
    o.message = @"Choose the app this gesture should open";
    if ([o runModal] != NSModalResponseOK || !o.URL) return nil;
    return [@"app:" stringByAppendingString:o.URL.path];
}
- (NSString *)recordShortcut {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Press the shortcut you want";
    alert.informativeText = @"For example ⌘T. Then click Save.";
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    __block NSString *result = nil;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        NSUInteger f = e.modifierFlags & 0xFFFF0000 & ~(NSUInteger)NSEventModifierFlagCapsLock;
        NSUInteger mods = NSEventModifierFlagCommand | NSEventModifierFlagControl
            | NSEventModifierFlagOption | NSEventModifierFlagShift;
        if (!(f & mods) && (e.keyCode == 36 || e.keyCode == 53)) return e;   // Return, Escape
        NSMutableString *s = [NSMutableString string];
        if (f & NSEventModifierFlagControl) [s appendString:@"⌃"];
        if (f & NSEventModifierFlagOption)  [s appendString:@"⌥"];
        if (f & NSEventModifierFlagShift)   [s appendString:@"⇧"];
        if (f & NSEventModifierFlagCommand) [s appendString:@"⌘"];
        NSDictionary *special = @{ @36: @"Return", @48: @"Tab", @49: @"Space", @51: @"Delete", @53: @"Esc",
            @123: @"←", @124: @"→", @125: @"↓", @126: @"↑", @122: @"F1", @120: @"F2", @99: @"F3",
            @118: @"F4", @96: @"F5", @97: @"F6", @98: @"F7", @100: @"F8", @101: @"F9", @109: @"F10",
            @103: @"F11", @111: @"F12" };
        NSString *name = special[@(e.keyCode)];
        [s appendString:name ? name : [e.charactersIgnoringModifiers uppercaseString]];
        result = [NSString stringWithFormat:@"key:%d:%llu\t%@", (int)e.keyCode, (unsigned long long)f, s];
        alert.messageText = [@"Shortcut: " stringByAppendingString:s];
        return nil;
    }];
    NSInteger answer = [alert runModal];
    [NSEvent removeMonitor:monitor];
    return answer == NSAlertFirstButtonReturn ? result : nil;
}
- (void)slid:(NSSlider *)s {
    [[NSUserDefaults standardUserDefaults] setDouble:s.doubleValue forKey:s.identifier];
    [self readSettings];
}
- (NSPopUpButton *)popup:(NSString *)key frame:(NSRect)f {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:f pullsDown:NO];
    p.identifier = key; p.target = self; p.action = @selector(picked:);
    [self fillPopup:p];
    [self.page addSubview:p];
    return p;
}
- (void)fingers:(NSString *)key choices:(NSArray *)choices x:(CGFloat)x y:(CGFloat)y {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x, y - 4, 200, 26) pullsDown:NO];
    NSInteger now = [[NSUserDefaults standardUserDefaults] integerForKey:key];
    for (NSNumber *n in choices) {
        NSString *t = n.intValue == 1 ? @"1 finger" : [NSString stringWithFormat:@"%d fingers", n.intValue];
        if ([key isEqualToString:@"slideFingers"] && n.intValue == 2) t = @"2 fingers (also scrolls)";
        if ([key isEqualToString:@"shapeFingers"] && n.intValue == 1) t = @"1 (also moves pointer)";
        if (n.intValue == 101) t = @"1 finger, double-tap";
        if ([key isEqualToString:@"tapFingers"] && n.intValue == 1) t = @"1 finger, single tap";
        if ([key hasSuffix:@"apFingers"] && n.intValue == 2) t = @"2 (also right-clicks)";
        [p addItemWithTitle:t];
        p.lastItem.tag = n.integerValue;
        if (n.integerValue == now) [p selectItem:p.lastItem];
    }
    p.identifier = key; p.target = self; p.action = @selector(pickedFingers:);
    [self.page addSubview:p];
}
- (void)pickedFingers:(NSPopUpButton *)p {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSInteger n = p.selectedItem.tag;
    NSString *other = [p.identifier isEqualToString:@"tapFingers"] ? @"extraFingers"
        : [p.identifier isEqualToString:@"extraFingers"] ? @"tapFingers" : nil;
    if (other && [d integerForKey:other] == n) {     // the two kinds of tap must differ: swap them
        NSInteger old = [d integerForKey:p.identifier];
        if (old < 2 || old > 5) old = n == 4 ? 3 : 4;     // one finger is only offered for the nine areas
        [d setInteger:old forKey:other];
        [d setInteger:n forKey:p.identifier];
        [self readSettings];
        [self performSelector:@selector(buildSettings) withObject:nil afterDelay:0];
        return;
    }
    [d setInteger:n forKey:p.identifier];
    [self readSettings];
}
- (void)pickedLayout:(NSPopUpButton *)p {
    NSArray *a = @[ @"prev", @"play", @"next" ];
    NSInteger way = p.selectedItem.tag;
    if (!way) return;
    for (int z = 0; z < 9; z++)
        [[NSUserDefaults standardUserDefaults] setObject:way == 1 ? a[z % 3] : way == 2 ? a[z / 3] : way == 3 ? a[2 - z / 3] : @"none"
            forKey:[NSString stringWithFormat:@"zone%d", z]];
    [self readSettings];
    [self performSelector:@selector(buildSettings) withObject:nil afterDelay:0];
}
- (NSButton *)button:(NSString *)title frame:(NSRect)f action:(SEL)action {
    NSButton *b = [[NSButton alloc] initWithFrame:f];
    b.title = title; b.bezelStyle = NSBezelStyleRounded; b.target = self; b.action = action;
    [self.page addSubview:b];
    return b;
}
- (void)startPage:(NSString *)title {
    NSTabViewItem *t = [[NSTabViewItem alloc] initWithIdentifier:title];
    t.label = title;
    self.page = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 390)];
    t.view = self.page;
    [self.tabs addTabViewItem:t];
}
- (void)buildSettings {                     // each page is 640 x 390, measured from the bottom
    NSInteger open = self.tabs ? [self.tabs indexOfTabViewItem:self.tabs.selectedTabViewItem] : 0;
    NSView *content = self.window.contentView;
    for (NSView *v in [content.subviews copy]) [v removeFromSuperview];
    self.tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(10, 56, 660, 436)];
    [content addSubview:self.tabs];

    [self startPage:@"Taps"];
    [self label:@"Tap with" frame:NSMakeRect(16, 352, 70, 20) bold:YES];
    [self fingers:@"tapFingers" choices:@[ @101, @1, @2, @3, @4, @5 ] x:88 y:352];
    [self label:@"Quick layout" frame:NSMakeRect(306, 352, 95, 20) bold:NO];
    NSPopUpButton *q = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(400, 348, 226, 26) pullsDown:NO];
    NSArray *ways = @[ @"Choose…", @"Previous left, next right", @"Previous top, next bottom",
        @"Next top, previous bottom", @"Clear all" ];
    for (NSUInteger i = 0; i < ways.count; i++) { [q addItemWithTitle:ways[i]]; q.lastItem.tag = (NSInteger)i; }
    q.target = self; q.action = @selector(pickedLayout:);
    [self.page addSubview:q];
    [self label:@"Your trackpad. Choose what a tap in each place does:" frame:NSMakeRect(16, 316, 600, 20) bold:NO];
    [self.page addSubview:[[PadView alloc] initWithFrame:NSMakeRect(16, 74, 608, 234)]];
    NSArray *names = @[ @"Top left", @"Top centre", @"Top right", @"Middle left", @"Centre", @"Middle right",
        @"Bottom left", @"Bottom centre", @"Bottom right" ];
    for (int z = 0; z < 9; z++) {
        CGFloat x = 16 + (z % 3) * 202.6, y = 74 + (2 - z / 3) * 78;
        [self label:names[(NSUInteger)z] frame:NSMakeRect(x + 14, y + 46, 170, 20) bold:NO];
        [self popup:[NSString stringWithFormat:@"zone%d", z] frame:NSMakeRect(x + 10, y + 14, 182, 26)];
    }
    [self label:@"Extra tap, anywhere" frame:NSMakeRect(16, 30, 150, 20) bold:YES];
    [self fingers:@"extraFingers" choices:@[ @2, @3, @4, @5 ] x:168 y:30];
    [self popup:@"extra" frame:NSMakeRect(376, 26, 250, 26)];

    [self startPage:@"Drawings"];
    [self label:@"Draw with" frame:NSMakeRect(16, 352, 80, 20) bold:YES];
    [self fingers:@"shapeFingers" choices:@[ @1, @2, @3, @4 ] x:98 y:352];
    [self label:@"Draw a shape anywhere on the trackpad to run its action." frame:NSMakeRect(16, 312, 600, 20) bold:NO];
    for (int i = 0; i < SHAPES; i++) {
        CGFloat x = 16 + i * 154;
        DrawView *v = [[DrawView alloc] initWithFrame:NSMakeRect(x, 154, 146, 146)];
        v.points = [NSMutableArray array];
        Shape s = [self shapeAt:i];
        if (s.used) for (int k = 0; k < SHAPE_PTS; k++) [v.points addObject:[NSValue valueWithPoint:NSMakePoint(s.p[k].x, s.p[k].y)]];
        [self.page addSubview:v];
        if (!s.used) [self label:@"Empty" frame:NSMakeRect(x + 52, 216, 60, 20) bold:NO];
        NSButton *b = [self button:s.used ? @"Redraw…" : @"Draw…" frame:NSMakeRect(x - 4, 116, 154, 32) action:@selector(openDraw:)];
        b.tag = i;
        [self popup:[NSString stringWithFormat:@"draw%d", i] frame:NSMakeRect(x - 2, 82, 150, 26)];
    }
    [self label:@"With 1 finger, draw big: small shapes are ignored. With 3 or 4, macOS swipes may also react." frame:NSMakeRect(16, 40, 600, 20) bold:NO];

    [self startPage:@"Edge slides"];
    [self label:@"Slide with" frame:NSMakeRect(16, 352, 80, 20) bold:YES];
    [self fingers:@"slideFingers" choices:@[ @1, @2, @3 ] x:98 y:352];
    [self label:@"Up and down the right edge" frame:NSMakeRect(16, 304, 220, 20) bold:NO];
    [self popup:@"slideRight" frame:NSMakeRect(240, 300, 250, 26)];
    [self label:@"Up and down the left edge" frame:NSMakeRect(16, 264, 220, 20) bold:NO];
    [self popup:@"slideLeft" frame:NSMakeRect(240, 260, 250, 26)];

    [self startPage:@"Sensitivity"];
    NSArray *sliders = @[       // key, label, min, max, left word, right word
        @[ @"speed", @"Slide speed", @1, @10, @"Slow", @"Fast" ],
        @[ @"edgeWidth", @"Edge strip width", @4, @20, @"Thin", @"Wide" ],
        @[ @"tapTime", @"Longest tap", @15, @60, @"Quick", @"Relaxed" ],
        @[ @"circleMin", @"Smallest drawing", @10, @40, @"Small", @"Big" ] ];
    CGFloat y = 352;
    for (NSArray *a in sliders) {
        [self label:a[1] frame:NSMakeRect(16, y, 150, 20) bold:NO];
        [self label:a[4] frame:NSMakeRect(170, y, 55, 20) bold:NO].alignment = NSTextAlignmentRight;
        NSSlider *s = [[NSSlider alloc] initWithFrame:NSMakeRect(232, y - 2, 260, 24)];
        s.identifier = a[0];
        s.minValue = [a[2] doubleValue]; s.maxValue = [a[3] doubleValue];
        s.doubleValue = [[NSUserDefaults standardUserDefaults] doubleForKey:a[0]];
        s.target = self; s.action = @selector(slid:);
        [self.page addSubview:s];
        [self label:a[5] frame:NSMakeRect(500, y, 80, 20) bold:NO];
        y -= 44;
    }

    [self startPage:@"General"];
    [self check:@"Show a message on screen for each gesture" key:@"messages" y:348];
    [self check:@"Feel a small click in the trackpad" key:@"clicks" y:314];
    NSButton *login = [self check:@"Open at login" key:nil y:280];
    login.state = [[NSFileManager defaultManager] fileExistsAtPath:[self agentPath]] ? NSControlStateValueOn : NSControlStateValueOff;
    login.action = @selector(toggleLogin:);
    [self label:@"Pause gestures in these apps" frame:NSMakeRect(16, 226, 400, 20) bold:YES];
    NSArray *paused = [[NSUserDefaults standardUserDefaults] arrayForKey:@"pausedApps"];
    NSMutableArray *pausedNames = [NSMutableArray array];
    for (NSString *p in paused) [pausedNames addObject:[[p componentsSeparatedByString:@"\t"] lastObject]];
    NSTextField *list = [self label:paused.count ? [pausedNames componentsJoinedByString:@", "] : @"None. Add games or drawing apps where a gesture could get in the way."
        frame:NSMakeRect(16, 176, 600, 42) bold:NO];
    list.textColor = [NSColor secondaryLabelColor];
    [self button:@"Add an app…" frame:NSMakeRect(12, 136, 130, 32) action:@selector(addPaused:)];
    if (paused.count) {
        NSPopUpButton *q2 = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(148, 139, 220, 26) pullsDown:YES];
        [q2 addItemWithTitle:@"Remove…"];
        for (NSUInteger i = 0; i < paused.count; i++) {
            NSMenuItem *m = [[NSMenuItem alloc] initWithTitle:pausedNames[i] action:NULL keyEquivalent:@""];
            m.representedObject = [[paused[i] componentsSeparatedByString:@"\t"] firstObject];
            [q2.menu addItem:m];
        }
        q2.target = self; q2.action = @selector(removePaused:);
        [self.page addSubview:q2];
    }

    self.page = content;
    self.lastLabel = [self label:[@"Last gesture: " stringByAppendingString:self.last]
        frame:NSMakeRect(20, 20, 310, 20) bold:NO];
    self.updateButton = [self button:@"" frame:NSMakeRect(342, 13, 160, 32) action:@selector(update:)];
    [self showUpdate];
    [self button:@"Reset to defaults" frame:NSMakeRect(510, 13, 156, 32) action:@selector(resetAll:)];
    [self.tabs selectTabViewItemAtIndex:open];
}
- (NSButton *)check:(NSString *)title key:(NSString *)key y:(CGFloat)y {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(16, y, 500, 24)];
    [b setButtonType:NSButtonTypeSwitch];
    b.title = title; b.identifier = key; b.target = self; b.action = @selector(checked:);
    if (key) b.state = [[NSUserDefaults standardUserDefaults] boolForKey:key] ? NSControlStateValueOn : NSControlStateValueOff;
    [self.page addSubview:b];
    return b;
}
- (void)checked:(NSButton *)b {
    [[NSUserDefaults standardUserDefaults] setBool:b.state == NSControlStateValueOn forKey:b.identifier];
    if (b.state != NSControlStateValueOn) return;
    if ([b.identifier isEqualToString:@"messages"]) showHud(@"Like this", -1); else click();
}
- (void)addPaused:(id)b {
    NSOpenPanel *o = [NSOpenPanel openPanel];
    o.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
    o.message = @"Gestures will do nothing while this app is in front";
    if ([o runModal] != NSModalResponseOK || !o.URL) return;
    NSString *bundle = [[NSBundle bundleWithURL:o.URL] bundleIdentifier];
    if (!bundle) { tell(@"That is not an app", @"Choose something from your Applications folder."); return; }
    [self pause:YES bundle:bundle name:[[o.URL lastPathComponent] stringByDeletingPathExtension]];
    [self performSelector:@selector(buildSettings) withObject:nil afterDelay:0];
}
- (void)removePaused:(NSPopUpButton *)p {
    [self pause:NO bundle:p.selectedItem.representedObject name:nil];
    [self performSelector:@selector(buildSettings) withObject:nil afterDelay:0];
}
- (void)pauseHere:(NSMenuItem *)i {
    NSRunningApplication *f = i.representedObject;
    [self pause:![self pausedIn:f.bundleIdentifier] bundle:f.bundleIdentifier name:f.localizedName];
    if (self.window) [self performSelector:@selector(buildSettings) withObject:nil afterDelay:0];
}
- (void)resetAll:(id)s {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    for (NSString *k in [self defaults]) [d removeObjectForKey:k];
    for (int i = 0; i < SHAPES; i++) [d removeObjectForKey:[NSString stringWithFormat:@"shape%d", i]];
    [self readSettings];
    [self buildSettings];
}
- (void)showSettings:(id)s {
    if (!self.window) {
        self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 504)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            backing:NSBackingStoreBuffered defer:NO];
        self.window.title = [@"Trackpad Gestures " stringByAppendingString:infoValue(@"CFBundleShortVersionString")];
        [self.window setReleasedWhenClosed:NO];
        [self buildSettings];
        [self.window center];
    }
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];
}

// ---- Drawing panel ----
- (void)openDraw:(NSButton *)b {
    if (recording) return;
    self.drawSlot = (int)b.tag;
    self.drawPanel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 505, 440)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    self.drawPanel.title = [NSString stringWithFormat:@"Drawing %d", self.drawSlot + 1];
    [self.drawPanel setReleasedWhenClosed:NO];
    self.page = self.drawPanel.contentView;
    self.drawText = [self label:@"" frame:NSMakeRect(20, 384, 465, 40) bold:NO];
    self.drawView = [[DrawView alloc] initWithFrame:NSMakeRect(20, 72, 465, 300)];
    self.drawView.points = [NSMutableArray array];
    self.drawView.live = YES;
    self.drawView.noMouse = cfg->shapeFingers == 1;   // the touches already draw it
    __weak App *me = self;
    self.drawView.finished = ^{ [me checkDrawing]; };
    [self.page addSubview:self.drawView];
    [self button:@"Draw again" frame:NSMakeRect(16, 16, 120, 32) action:@selector(drawAgain:)];
    [self button:@"Cancel" frame:NSMakeRect(284, 16, 100, 32) action:@selector(closeDraw:)];
    self.drawSave = [self button:@"Save" frame:NSMakeRect(388, 16, 100, 32) action:@selector(saveDraw:)];
    [self.drawSave setEnabled:NO];
    [self drawAgain:nil];
    [self.drawPanel center];
    [self.drawPanel makeKeyAndOrderFront:nil];
    recording = 1;
}
- (void)drawAgain:(id)b {
    self.drawState = D_WAIT;                 // the finger that clicked must lift first
    [self.drawView.points removeAllObjects];
    [self.drawView setNeedsDisplay:YES];
    [self.drawSave setEnabled:NO];
    int n = cfg->shapeFingers;
    self.drawText.stringValue = n == 1
        ? @"Draw your shape on the trackpad with 1 finger, then lift. The pointer will move too; that is fine."
        : [NSString stringWithFormat:@"Draw your shape on the trackpad with %d fingers, then lift. Or click and drag in the box.", n];
}
- (void)recordPoint:(Pt)p fingers:(int)n {
    if (!recording || self.drawState == D_DONE) return;
    if (n == 0) {
        if (self.drawState == D_WAIT) self.drawState = D_READY;
        else if (self.drawState == D_DRAWING) { self.drawState = D_READY; [self checkDrawing]; }
        return;
    }
    if (n != cfg->shapeFingers || self.drawState == D_WAIT) return;
    if (self.drawState == D_READY) {
        self.drawState = D_DRAWING;
        [self.drawView.points removeAllObjects];
        [self.drawSave setEnabled:NO];
    }
    NSPoint last = self.drawView.points.count ? [self.drawView.points.lastObject pointValue] : NSMakePoint(-9, -9);
    if (hypot(p.x - last.x, p.y - last.y) > 0.01) [self.drawView add:p];
}
- (BOOL)currentDrawing:(Shape *)s problem:(NSString **)why {
    int n = (int)MIN(self.drawView.points.count, (NSUInteger)2000);
    Pt p[2000];
    for (int i = 0; i < n; i++) {
        NSPoint q = [self.drawView.points[(NSUInteger)i] pointValue];
        p[i] = (Pt){ q.x, q.y };
    }
    if (n < 6 || pathSize(p, n) < fmax(cfg->shapeFingers == 1 ? ONE_MIN : 0.18, cfg->shapeMin) || !makeShape(p, n, s)) { *why = @"That was too small. Draw it bigger."; return NO; }
    if (pathBend(p, n) < 0.18) { *why = @"A straight line is too much like scrolling. Try a shape with a bend, such as V, Z or a circle."; return NO; }
    for (int i = 0; i < SHAPES; i++) {
        Shape o = [self shapeAt:i];
        if (i != self.drawSlot && o.used && shapeGap(s, &o) < SHAPE_MATCH) {
            *why = [NSString stringWithFormat:@"That looks too much like drawing %d. Try something different.", i + 1];
            return NO;
        }
    }
    return YES;
}
- (void)checkDrawing {
    Shape s; NSString *why = nil;
    BOOL ok = [self currentDrawing:&s problem:&why];
    self.drawText.stringValue = ok ? @"Looks good. Click Save, or Draw again to replace it." : why;
    [self.drawSave setEnabled:ok];
    if (ok) self.drawState = D_DONE;         // keep it, so moving the pointer to Save does not start a new one
}
- (void)saveDraw:(id)b {
    Shape s; NSString *why = nil;
    if (![self currentDrawing:&s problem:&why]) return;
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < SHAPE_PTS; i++) { [a addObject:@(s.p[i].x)]; [a addObject:@(s.p[i].y)]; }
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:a forKey:[NSString stringWithFormat:@"shape%d", self.drawSlot]];
    NSString *key = [NSString stringWithFormat:@"draw%d", self.drawSlot];
    if ([[d stringForKey:key] isEqualToString:@"none"]) [d setObject:@"play" forKey:key];   // so it does something at once
    [self closeDraw:nil];
    [self readSettings];
    [self buildSettings];
}
- (void)closeDraw:(id)b {
    recording = 0;
    [self.drawPanel orderOut:nil];
}

// ---- Menu ----
- (NSMenuItem *)add:(NSString *)title to:(NSMenu *)menu action:(SEL)action {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    i.target = self;
    [menu addItem:i];
    return i;
}
- (void)add:(NSString *)title key:(NSString *)key to:(NSMenu *)menu {
    NSMenuItem *i = [self add:title to:menu action:@selector(toggle:)];
    i.representedObject = key;
    i.state = [[NSUserDefaults standardUserDefaults] boolForKey:key] ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    if (!AXIsProcessTrusted())
        [self add:@"⚠️ Allow Accessibility access…" to:menu action:@selector(openPrivacy:)];
    [self add:[NSString stringWithFormat:@"Trackpads found: %d", padCount] to:menu action:NULL];
    [self add:[@"Last gesture: " stringByAppendingString:self.last] to:menu action:NULL];
    [menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Settings…" to:menu action:@selector(showSettings:)];
    [self add:@"Gestures on" key:@"enabled" to:menu];
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (front.bundleIdentifier && ![front.bundleIdentifier isEqualToString:[[NSBundle mainBundle] bundleIdentifier]]) {
        NSMenuItem *p = [self add:[@"Pause in " stringByAppendingString:front.localizedName ? front.localizedName : @"this app"]
            to:menu action:@selector(pauseHere:)];
        p.representedObject = front;
        p.state = [self pausedIn:front.bundleIdentifier] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *login = [self add:@"Open at login" to:menu action:@selector(toggleLogin:)];
    login.state = [[NSFileManager defaultManager] fileExistsAtPath:[self agentPath]]
        ? NSControlStateValueOn : NSControlStateValueOff;
    [self add:[self updateTitle] to:menu action:self.updating ? NULL : @selector(update:)];
    [self add:@"Reconnect trackpads" to:menu action:@selector(reconnect:)];
    [self add:@"Quit" to:menu action:@selector(quit:)];
}
- (void)toggle:(NSMenuItem *)i {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:![d boolForKey:i.representedObject] forKey:i.representedObject];
    [self readSettings];
}
- (void)writeAgent {
    NSString *path = [self agentPath];
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
        withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{ @"Label": @"local.trackpad-gestures", @"RunAtLoad": @YES,
        @"ProgramArguments": @[ @"/usr/bin/open", [[NSBundle mainBundle] bundlePath] ] }
        writeToFile:path atomically:YES];
}
- (void)toggleLogin:(id)s {
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:[self agentPath]]) [fm removeItemAtPath:[self agentPath] error:NULL];
    else [self writeAgent];
}
- (void)openPrivacy:(id)s {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)reconnect:(id)s { connectPads(); }
- (void)quit:(id)s { [NSApp terminate:nil]; }
@end

#ifdef PICTURES
#include "pictures.h"
#endif

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--update")) {     // the same update without a window, used by the tests
            NSDictionary *j = latestVersion();
            NSString *problem = !j ? @"no answer from the website" : !isNewer(j[@"version"]) ? @"already up to date" : installVersion(j);
            printf("%s\n", problem ? problem.UTF8String : "updated");
            return problem ? 1 : 0;
        }
        app = [[App alloc] init];
        [NSApplication sharedApplication];
#ifdef PICTURES                               // test build: prints pictures of the windows and quits
        takePictures();
        return 0;
#endif
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp setDelegate:app];
        [NSApp run];
    }
    return 0;
}
