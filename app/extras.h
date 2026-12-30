// On-screen messages, trackpad clicks, window snapping and the pickers for websites and Shortcuts.

@interface HudView : NSView
@property (copy) NSString *text;
@property double level;                     // 0..1 shows a bar, below 0 shows only the text
@end
@implementation HudView
- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    [[NSColor colorWithSRGBRed:0.01 green:0.13 blue:0.17 alpha:0.94] set];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:20 yRadius:20] fill];
    NSDictionary *look = @{ NSFontAttributeName: [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: [NSColor whiteColor] };
    NSSize s = [self.text sizeWithAttributes:look];
    BOOL bar = self.level >= 0;
    [self.text drawAtPoint:NSMakePoint((b.size.width - s.width) / 2, bar ? 36 : (b.size.height - s.height) / 2) withAttributes:look];
    if (!bar) return;
    NSRect line = NSMakeRect(24, 20, b.size.width - 48, 7);
    [[NSColor colorWithWhite:1 alpha:0.22] set];
    [[NSBezierPath bezierPathWithRoundedRect:line xRadius:3.5 yRadius:3.5] fill];
    line.size.width = fmax(7, line.size.width * fmin(1, self.level));
    [[NSColor colorWithSRGBRed:0.89 green:0.38 blue:0.18 alpha:1] set];
    [[NSBezierPath bezierPathWithRoundedRect:line xRadius:3.5 yRadius:3.5] fill];
}
@end

static NSSize hudSize(NSString *text, double level) {
    CGFloat w = [text sizeWithAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold] }].width;
    return NSMakeSize(ceil(fmin(520, fmax(level >= 0 ? 250 : 130, w + 56))), 72);
}

static void showHud(NSString *text, double level) {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"messages"]) return;
    static NSPanel *panel; static HudView *view; static int turn;
    if (!panel) {
        panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 250, 72)
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        [panel setReleasedWhenClosed:NO];
        [panel setOpaque:NO]; panel.backgroundColor = [NSColor clearColor]; [panel setHasShadow:YES];
        [panel setIgnoresMouseEvents:YES]; [panel setHidesOnDeactivate:NO];
        panel.level = NSStatusWindowLevel;
        panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary
            | NSWindowCollectionBehaviorFullScreenAuxiliary;
        view = [[HudView alloc] initWithFrame:NSMakeRect(0, 0, 250, 72)];
        panel.contentView = view;
    }
    view.text = text; view.level = level;
    NSScreen *screen = [NSScreen mainScreen];
    for (NSScreen *s in [NSScreen screens]) if (NSPointInRect([NSEvent mouseLocation], s.frame)) screen = s;
    NSRect v = screen.visibleFrame; NSSize size = hudSize(text, level);
    [panel setFrame:NSMakeRect(NSMidX(v) - size.width / 2, NSMinY(v) + 90, size.width, size.height) display:YES];
    [view setNeedsDisplay:YES]; [panel invalidateShadow];
    [panel.animator setAlphaValue:1]; panel.alphaValue = 1;
    [panel orderFrontRegardless];
    int mine = ++turn;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (mine != turn) return;            // something newer is showing
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) { c.duration = 0.25; panel.animator.alphaValue = 0; }
            completionHandler:^{ if (mine == turn) [panel orderOut:nil]; }];
    });
}

static void click(void) {                    // a small click you can feel in the trackpad
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"clicks"])
        [[NSHapticFeedbackManager defaultPerformer] performFeedbackPattern:NSHapticFeedbackPatternAlignment
            performanceTime:NSHapticFeedbackPerformanceTimeNow];
}

// Moves the window in front. x and w are shares of the screen's free width.
static BOOL snapWindow(double x, double w) {
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (!front) return NO;
    AXUIElementRef a = AXUIElementCreateApplication(front.processIdentifier);
    CFTypeRef win = NULL, value = NULL;
    AXError e = AXUIElementCopyAttributeValue(a, kAXFocusedWindowAttribute, &win);
    CFRelease(a);
    if (e != kAXErrorSuccess || !win) return NO;
    CGPoint p = { 0, 0 }; CGSize s = { 0, 0 };
    if (AXUIElementCopyAttributeValue(win, kAXPositionAttribute, &value) == kAXErrorSuccess && value) { AXValueGetValue(value, kAXValueTypeCGPoint, &p); CFRelease(value); value = NULL; }
    if (AXUIElementCopyAttributeValue(win, kAXSizeAttribute, &value) == kAXErrorSuccess && value) { AXValueGetValue(value, kAXValueTypeCGSize, &s); CFRelease(value); }
    CGFloat top = NSMaxY([[NSScreen screens][0] frame]);      // window positions count down from here
    NSPoint middle = NSMakePoint(p.x + s.width / 2, top - p.y - s.height / 2);
    NSScreen *screen = [NSScreen mainScreen];
    for (NSScreen *q in [NSScreen screens]) if (NSPointInRect(middle, q.frame)) screen = q;
    NSRect v = screen.visibleFrame;
    p = CGPointMake(v.origin.x + v.size.width * x, top - NSMaxY(v));
    s = CGSizeMake(v.size.width * w, v.size.height);
    AXValueRef ps = AXValueCreate(kAXValueTypeCGPoint, &p), ss = AXValueCreate(kAXValueTypeCGSize, &s);
    AXUIElementSetAttributeValue(win, kAXSizeAttribute, ss);
    BOOL ok = AXUIElementSetAttributeValue(win, kAXPositionAttribute, ps) == kAXErrorSuccess;
    AXUIElementSetAttributeValue(win, kAXSizeAttribute, ss);  // again: the first try may have been cut at the screen edge
    CFRelease(ps); CFRelease(ss); CFRelease(win);
    return ok;
}

static NSString *chooseSite(void) {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Which website should this gesture open?";
    [a addButtonWithTitle:@"Save"]; [a addButtonWithTitle:@"Cancel"];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
    f.placeholderString = @"youtube.com";
    a.accessoryView = f;
    a.window.initialFirstResponder = f;
    if ([a runModal] != NSAlertFirstButtonReturn) return nil;
    NSString *s = [f.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!s.length) return nil;
    if (![s hasPrefix:@"https://"] && ![s hasPrefix:@"http://"]) s = [@"https://" stringByAppendingString:s];
    NSURL *u = [NSURL URLWithString:s];
    if (!u.host.length) { tell(@"That address does not look right", @"Try something like youtube.com"); return nil; }
    return [@"site:" stringByAppendingString:s];
}

static NSString *chooseShortcut(void) {
    NSString *tool = @"/usr/bin/shortcuts";
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:tool]) { tell(@"Shortcuts needs macOS 12 or newer", @""); return nil; }
    NSTask *t = [[NSTask alloc] init]; NSPipe *out = [NSPipe pipe];
    t.launchPath = tool; t.arguments = @[ @"list" ]; t.standardOutput = out;
    @try { [t launch]; } @catch (NSException *e) { return nil; }
    NSData *d = [[out fileHandleForReading] readDataToEndOfFile];
    [t waitUntilExit];
    NSString *all = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 300, 26) pullsDown:NO];
    for (NSString *n in [all componentsSeparatedByString:@"\n"]) if (n.length) [p addItemWithTitle:n];
    if (!p.numberOfItems) { tell(@"You have no Shortcuts yet", @"Make one in Apple's Shortcuts app, then choose it here."); return nil; }
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Which Shortcut should this gesture run?";
    [a addButtonWithTitle:@"Save"]; [a addButtonWithTitle:@"Cancel"];
    a.accessoryView = p;
    return [a runModal] == NSAlertFirstButtonReturn ? [@"cut:" stringByAppendingString:p.titleOfSelectedItem] : nil;
}
