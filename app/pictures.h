// Test build only: draws every settings page and the messages, and prints them as text.
static void printPicture(NSString *name, NSView *v) {
    [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    NSString *t = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] base64EncodedStringWithOptions:0];
    for (NSUInteger i = 0; i < t.length; i += 3000)
        printf("PIC %s %s\n", name.UTF8String, [t substringWithRange:NSMakeRange(i, MIN((NSUInteger)3000, t.length - i))].UTF8String);
}
static void check(BOOL ok, const char *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); if (!ok) exit(1); }
static void takePictures(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d registerDefaults:[app defaults]];
    app.last = @"centre tap → Play / pause";
    [d setObject:@"site:https://youtube.com" forKey:@"zone0"];
    [d setObject:@"winleft" forKey:@"zone3"]; [d setObject:@"winright" forKey:@"zone5"];
    [app readSettings];
    [app pause:YES bundle:@"com.example.game" name:@"Example Game"];
    check([app pausedIn:@"com.example.game"], "an app can be paused");
    check(![app pausedIn:@"com.apple.finder"], "other apps are not paused");
    [app pause:YES bundle:@"com.example.game" name:@"Example Game"];
    check([d arrayForKey:@"pausedApps"].count == 1, "pausing twice adds it once");
    check([labelFor(@"site:https://youtube.com") isEqualToString:@"Open youtube.com"], "website label");
    check([labelFor(@"cut:My Shortcut") isEqualToString:@"Run My Shortcut"], "Shortcut label");
    [app showSettings:nil];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
    for (NSInteger i = 0; i < app.tabs.numberOfTabViewItems; i++) {
        [app.tabs selectTabViewItemAtIndex:i];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        printPicture([NSString stringWithFormat:@"page%ld", (long)i], app.window.contentView);
    }
    for (int i = 0; i < 2; i++) {
        NSString *t = i ? @"Brightness" : @"Next song"; double level = i ? 0.6 : -1;
        HudView *h = [[HudView alloc] initWithFrame:(NSRect){ NSZeroPoint, hudSize(t, level) }];
        h.text = t; h.level = level;
        printPicture(i ? @"hud1" : @"hud0", h);
        showHud(t, level);
    }
    click();
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
    [app pause:NO bundle:@"com.example.game" name:nil];
    check(![app pausedIn:@"com.example.game"], "an app can be resumed");
    printf("All window tests passed\n");
}
