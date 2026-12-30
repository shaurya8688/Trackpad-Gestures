// Updates. The website holds latest.json { version, file, notes } and the zip it names.
// A download is only installed if it was signed with the same key as the running app.
#import <Security/Security.h>

static NSString *infoValue(NSString *key) { return [[NSBundle mainBundle] objectForInfoDictionaryKey:key]; }

static NSData *fetchFile(NSString *name) {
    NSString *base = infoValue(@"UpdateURL");
    if (![base hasPrefix:@"https://"] && ![base hasPrefix:@"file:///"]) return nil;
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:name]];
    if (!url) return nil;
    NSURLRequest *r = [NSURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSData *result = nil;
    [[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *res, NSError *e) {
        BOOL ok = !e && (![res isKindOfClass:[NSHTTPURLResponse class]] || [(NSHTTPURLResponse *)res statusCode] == 200);
        if (ok) result = d;
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return result;
}

static BOOL onlyHas(NSString *s, NSString *allowed) {
    if (![s isKindOfClass:[NSString class]] || !s.length) return NO;
    NSCharacterSet *other = [[NSCharacterSet characterSetWithCharactersInString:allowed] invertedSet];
    return [s rangeOfCharacterFromSet:other].location == NSNotFound;
}

static BOOL isNewer(NSString *version) {
    return [version compare:infoValue(@"CFBundleShortVersionString") options:NSNumericSearch] == NSOrderedDescending;
}

// Slow: call off the main thread. nil means the website could not be read.
static NSDictionary *latestVersion(void) {
    NSData *d = fetchFile(@"latest.json");
    NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    if (![j isKindOfClass:[NSDictionary class]]) return nil;
    if (!onlyHas(j[@"version"], @"0123456789.")) return nil;
    if (!onlyHas(j[@"file"], @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")) return nil;
    return j;
}

static BOOL signedLikeMe(NSURL *bundle) {
    SecCodeRef me = NULL; SecStaticCodeRef mine = NULL, theirs = NULL; SecRequirementRef rule = NULL;
    BOOL ok = SecCodeCopySelf(kSecCSDefaultFlags, &me) == errSecSuccess
        && SecCodeCopyStaticCode(me, kSecCSDefaultFlags, &mine) == errSecSuccess
        && SecCodeCopyDesignatedRequirement(mine, kSecCSDefaultFlags, &rule) == errSecSuccess
        && SecStaticCodeCreateWithPath((__bridge CFURLRef)bundle, kSecCSDefaultFlags, &theirs) == errSecSuccess
        && SecStaticCodeCheckValidity(theirs, kSecCSCheckAllArchitectures | kSecCSStrictValidate, rule) == errSecSuccess;
    if (me) CFRelease(me);
    if (mine) CFRelease(mine);
    if (theirs) CFRelease(theirs);
    if (rule) CFRelease(rule);
    return ok;
}

static int runTool(NSString *path, NSArray *args) {
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = path; t.arguments = args;
    @try { [t launch]; } @catch (NSException *e) { return -1; }
    [t waitUntilExit];
    return t.terminationStatus;
}

// Slow: call off the main thread. Returns nil when the new app is in place, or what went wrong.
static NSString *installVersion(NSDictionary *latest) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *here = [[NSBundle mainBundle] bundleURL];
    if ([here.path containsString:@"/AppTranslocation/"])
        return @"Move Trackpad Gestures to your Applications folder first, then update.";
    NSData *zip = fetchFile(latest[@"file"]);
    if (!zip) return @"The download did not finish. Check your internet connection and try again.";
    NSURL *tmp = [fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
        appropriateForURL:here create:YES error:NULL];
    if (!tmp) return @"This folder can't be changed. Move the app to Applications inside your home folder and try again.";
    NSString *problem = nil;
    NSString *zipPath = [tmp.path stringByAppendingPathComponent:@"new.zip"];
    NSString *out = [tmp.path stringByAppendingPathComponent:@"new"];
    NSURL *fresh = [NSURL fileURLWithPath:[out stringByAppendingPathComponent:@"Trackpad Gestures.app"]];
    if (![zip writeToFile:zipPath atomically:YES] || runTool(@"/usr/bin/ditto", @[ @"-x", @"-k", zipPath, out ]) != 0)
        problem = @"The download could not be opened. Try again.";
    else if (!signedLikeMe(fresh))
        problem = @"The download is not signed by the maker of this app, so it was not installed.";
    else {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
            [fresh.path stringByAppendingPathComponent:@"Contents/Info.plist"]];
        NSError *e = nil;
        if (![info[@"CFBundleShortVersionString"] isEqual:latest[@"version"]] || !isNewer(latest[@"version"]))
            problem = @"The website offered the wrong version, so nothing was changed.";
        else if (![fm replaceItemAtURL:here withItemAtURL:fresh backupItemName:nil options:0 resultingItemURL:NULL error:&e])
            problem = [NSString stringWithFormat:@"The app could not be replaced. %@", e.localizedDescription];
    }
    [fm removeItemAtURL:tmp error:NULL];
    return problem;
}

// Opens the app at this path as soon as this copy has quit.
static void reopenAndQuit(NSString *path) {
    NSString *wait = [NSString stringWithFormat:@"while kill -0 %d 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$0\"",
        [[NSProcessInfo processInfo] processIdentifier]];
    [NSTask launchedTaskWithLaunchPath:@"/bin/sh" arguments:@[ @"-c", wait, path ]];
    [NSApp terminate:nil];
}

static void tell(NSString *title, NSString *text) {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = title; a.informativeText = text ? text : @"";
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
}

// Opened straight from Downloads? Offer to move, because macOS runs such copies from a read-only place.
static BOOL offerMove(void) {
    NSString *here = [[NSBundle mainBundle] bundlePath], *home = NSHomeDirectory();
    if (![here containsString:@"/AppTranslocation/"] && ![here hasPrefix:@"/Volumes/"]
        && ![here hasPrefix:[home stringByAppendingPathComponent:@"Downloads/"]]) return NO;
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Move to your Applications folder?";
    a.informativeText = @"Trackpad Gestures needs to be there to update itself.";
    [a addButtonWithTitle:@"Move and open"];
    [a addButtonWithTitle:@"Not now"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] != NSAlertFirstButtonReturn) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *own = [home stringByAppendingPathComponent:@"Applications"];
    NSString *name = @"Trackpad Gestures.app";
    NSString *old = [own stringByAppendingPathComponent:name];
    NSString *to = [fm fileExistsAtPath:old] || ![fm isWritableFileAtPath:@"/Applications"]
        ? old : [@"/Applications" stringByAppendingPathComponent:name];
    [fm createDirectoryAtPath:[to stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    NSError *e = nil;
    if ([fm fileExistsAtPath:to] && ![fm trashItemAtURL:[NSURL fileURLWithPath:to] resultingItemURL:NULL error:&e]) {
        tell(@"The app could not be moved", e.localizedDescription); return NO;
    }
    if (![fm copyItemAtPath:here toPath:to error:&e]) { tell(@"The app could not be moved", e.localizedDescription); return NO; }
    runTool(@"/usr/bin/xattr", @[ @"-dr", @"com.apple.quarantine", to ]);   // you already approved this copy
    reopenAndQuit(to);
    return YES;
}
