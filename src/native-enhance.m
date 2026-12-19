/*
 * opamp-enhance — OpAmp 0.4.7 简体中文界面 + Dock 悬停正在播放面板
 *
 * Loaded into OpAmp via LC_LOAD_DYLIB. It localizes AppKit menus, shows a
 * now-playing card above the focused Dock icon, and provides previous,
 * play/pause, next and draggable progress controls.
 *
 * Optional diagnostics: create /tmp/opamp-enhance-debug, then the library
 * appends diagnostic messages to /tmp/opamp-enhance.log. Remove the marker
 * file to disable logging. No diagnostics are written by default.
 */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WebKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <sys/stat.h>

#pragma mark - Debug logging (enabled only while /tmp/opamp-enhance-debug exists)

static void OscLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void OscLog(NSString *format, ...) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:@"/tmp/opamp-enhance-debug"]) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], message];
    NSString *path = @"/tmp/opamp-enhance.log";
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) {
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    if (!handle) return;
    @try {
        [handle seekToEndOfFile];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    } @catch (__unused NSException *exception) {
    } @finally {
        [handle closeFile];
    }
}

static void ArtworkLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void ArtworkLog(NSString *format, ...) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:@"/tmp/opamp-enhance-debug"]) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n",
                      [NSDateFormatter localizedStringFromDate:NSDate.date
                                                    dateStyle:NSDateFormatterNoStyle
                                                    timeStyle:NSDateFormatterMediumStyle],
                      message];
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    [lock lock];
    NSString *path = @"/tmp/opamp-enhance-artwork.log";
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (handle) {
        @try {
            [handle seekToEndOfFile];
            [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (__unused NSException *exception) {
        } @finally {
            [handle closeFile];
        }
    }
    [lock unlock];
}

#pragma mark - WebKit artwork decoding fix

static NSUInteger OpAmpNextArtworkRequestID = 0;

@interface OpAmpArtworkTaskProxy : NSObject <WKURLSchemeTask>
@property (nonatomic, strong) id<WKURLSchemeTask> target;
@property (nonatomic, assign) NSUInteger requestID;
@property (nonatomic, copy) NSString *urlString;
@property (nonatomic, assign) CFAbsoluteTime startedAt;
@property (nonatomic, assign) NSUInteger receivedBytes;
@property (nonatomic, copy) NSString *firstBytes;
@property (nonatomic, assign) BOOL sawNullBytes;
@property (nonatomic, assign) BOOL terminal;
@property (nonatomic, strong) NSURLRequest *effectiveRequest;
@property (nonatomic, copy) NSURL *originalURL;
@property (nonatomic, assign) BOOL usedCachedFallback;
@end

@implementation OpAmpArtworkTaskProxy
- (NSURLRequest *)request {
    return self.effectiveRequest ?: self.target.request;
}

- (void)didReceiveResponse:(NSURLResponse *)response {
    NSString *mime = response.MIMEType ?: @"";
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
        ? [(NSHTTPURLResponse *)response statusCode] : -1;
    long long expected = response.expectedContentLength;
    NSDictionary *headers = [response isKindOfClass:NSHTTPURLResponse.class]
        ? [(NSHTTPURLResponse *)response allHeaderFields] : @{};
    ArtworkLog(@"#%lu RESPONSE url=%@ fallback=%@ mime=%@ status=%ld expected=%lld headers=%@",
               (unsigned long)self.requestID, self.urlString,
               self.usedCachedFallback ? self.effectiveRequest.URL.absoluteString : @"no",
               mime, (long)status, expected, headers);
    NSURLResponse *forwarded = response;
    if (self.usedCachedFallback && self.originalURL) {
        if ([response isKindOfClass:NSHTTPURLResponse.class]) {
            forwarded = [[NSHTTPURLResponse alloc] initWithURL:self.originalURL
                                                    statusCode:[(NSHTTPURLResponse *)response statusCode]
                                                   HTTPVersion:@"HTTP/1.1"
                                                  headerFields:[(NSHTTPURLResponse *)response allHeaderFields]];
        } else {
            forwarded = [[NSURLResponse alloc] initWithURL:self.originalURL
                                                 MIMEType:response.MIMEType
                                    expectedContentLength:response.expectedContentLength
                                         textEncodingName:response.textEncodingName];
        }
    }
    [self.target didReceiveResponse:forwarded];
}

- (void)didReceiveData:(NSData *)data {
    if (self.receivedBytes == 0 && data.length > 0) {
        NSData *head = [data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)16, data.length))];
        self.firstBytes = [head description];
    }
    self.receivedBytes += data.length;
    if (!self.sawNullBytes && data.length > 0) {
        const uint8_t *bytes = data.bytes;
        NSUInteger check = MIN((NSUInteger)256, data.length);
        BOOL allZero = YES;
        for (NSUInteger i = 0; i < check; i++) {
            if (bytes[i] != 0) { allZero = NO; break; }
        }
        if (allZero) self.sawNullBytes = YES;
    }
    [self.target didReceiveData:data];
}

- (void)didFinish {
    self.terminal = YES;
    NSTimeInterval elapsed = CFAbsoluteTimeGetCurrent() - self.startedAt;
    ArtworkLog(@"#%lu FINISH url=%@ fallback=%@ elapsed=%.3fs bytes=%lu nullBytes=%@ head=%@",
               (unsigned long)self.requestID, self.urlString,
               self.usedCachedFallback ? self.effectiveRequest.URL.absoluteString : @"no",
               elapsed,
               (unsigned long)self.receivedBytes, self.sawNullBytes ? @"yes" : @"no",
               self.firstBytes ?: @"");
    [self.target didFinish];
}

- (void)didFailWithError:(NSError *)error {
    self.terminal = YES;
    NSTimeInterval elapsed = CFAbsoluteTimeGetCurrent() - self.startedAt;
    ArtworkLog(@"#%lu FAIL url=%@ elapsed=%.3fs bytes=%lu error=%@ userInfo=%@",
               (unsigned long)self.requestID, self.urlString, elapsed,
               (unsigned long)self.receivedBytes, error, error.userInfo);
    [self.target didFailWithError:error];
}
@end

#pragma mark - Cached artwork size fallback

static NSString *OpAmpSHA256Prefix16(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    if (!data || CC_SHA256(data.bytes, (CC_LONG)data.length, digest) != digest) return nil;
    NSMutableString *hex = [NSMutableString stringWithCapacity:32];
    for (NSUInteger i = 0; i < 16; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static NSString *OpAmpArtworkCacheDirectory(void) {
    NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
    NSString *bundle = [NSBundle mainBundle].bundleIdentifier ?: @"com.itsnwa.opamp";
    return [[caches stringByAppendingPathComponent:bundle] stringByAppendingPathComponent:@"artwork"];
}

static BOOL OpAmpParseDimensions(NSString *value, NSUInteger *width, NSUInteger *height) {
    NSRange separator = [value rangeOfString:@"x" options:NSBackwardsSearch];
    if (separator.location == NSNotFound || separator.location == 0 || separator.location + 1 >= value.length) return NO;
    NSString *left = [value substringToIndex:separator.location];
    NSString *right = [value substringFromIndex:separator.location + 1];
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    if ([left rangeOfCharacterFromSet:nonDigits].location != NSNotFound ||
        [right rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return NO;
    long long w = left.longLongValue, h = right.longLongValue;
    if (w <= 0 || h <= 0 || w > 16384 || h > 16384) return NO;
    if (width) *width = (NSUInteger)w;
    if (height) *height = (NSUInteger)h;
    return YES;
}

static NSString *OpAmpArtworkCachePathForURL(NSURL *url, NSUInteger *outWidth, NSUInteger *outHeight) {
    if (![url.scheme.lowercaseString isEqualToString:@"artwork"]) return nil;
    NSURLComponents *pathComponents = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSArray<NSString *> *rawParts = [pathComponents.percentEncodedPath componentsSeparatedByString:@"/"];
    if (rawParts.count < 3) return nil;
    NSString *serverID = [rawParts[1] stringByRemovingPercentEncoding] ?: rawParts[1];
    NSString *dimension = [rawParts[2] stringByRemovingPercentEncoding] ?: rawParts[2];
    NSUInteger width = 0, height = 0;
    if (serverID.length == 0 || !OpAmpParseDimensions(dimension, &width, &height)) return nil;

    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSString *thumb = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"thumb"]) { thumb = item.value; break; }
    }
    if (thumb.length == 0) return nil;

    NSString *base = thumb;
    NSString *timestamp = @"0";
    NSString *cacheDimension = @"0x0";
    NSRange slash = [thumb rangeOfString:@"/" options:NSBackwardsSearch];
    if (slash.location != NSNotFound && slash.location + 1 < thumb.length) {
        NSString *tail = [thumb substringFromIndex:slash.location + 1];
        NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
        if (tail.length > 0 && [tail rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
            base = [thumb substringToIndex:slash.location];
            timestamp = tail;
            cacheDimension = dimension;
        }
    }
    NSString *hash = OpAmpSHA256Prefix16([NSString stringWithFormat:@"%@\n%@", serverID, base]);
    if (hash.length < 2) return nil;
    if (outWidth) *outWidth = width;
    if (outHeight) *outHeight = height;
    return [[OpAmpArtworkCacheDirectory() stringByAppendingPathComponent:[hash substringToIndex:2]]
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@-%@", hash, timestamp, cacheDimension]];
}

static BOOL OpAmpCachedArtworkReadable(NSString *path) {
    if (path.length == 0) return NO;
    struct stat info;
    return stat(path.fileSystemRepresentation, &info) == 0 && S_ISREG(info.st_mode) && info.st_size > 0;
}

static NSURL *OpAmpFallbackArtworkURL(NSURL *originalURL, NSString *exactCachePath) {
    // A readable exact-size cache entry is already served in a few milliseconds
    // by OpAmp's own protocol handler and needs no wrapping.
    if (exactCachePath.length == 0 || OpAmpCachedArtworkReadable(exactCachePath)) return nil;
    NSUInteger targetWidth = 0, targetHeight = 0;
    NSString *unused = OpAmpArtworkCachePathForURL(originalURL, &targetWidth, &targetHeight);
    if (unused.length == 0 || targetWidth == 0 || targetHeight == 0) return nil;

    NSString *directory = exactCachePath.stringByDeletingLastPathComponent;
    NSString *filename = exactCachePath.lastPathComponent;
    NSRange lastDash = [filename rangeOfString:@"-" options:NSBackwardsSearch];
    if (lastDash.location == NSNotFound) return nil;
    NSRange prefixRange = NSMakeRange(0, lastDash.location + 1); // "<hash>-<timestamp>-"
    NSString *prefix = [filename substringWithRange:prefixRange];
    NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:nil];
    if (entries.count == 0) return nil;

    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    for (NSString *entry in entries) {
        if (![entry hasPrefix:prefix] || [entry isEqualToString:filename]) continue;
        NSString *dimension = [entry substringFromIndex:prefix.length];
        NSUInteger width = 0, height = 0;
        if (!OpAmpParseDimensions(dimension, &width, &height)) continue;
        NSString *path = [directory stringByAppendingPathComponent:entry];
        if (!OpAmpCachedArtworkReadable(path)) continue;
        BOOL fits = width <= targetWidth && height <= targetHeight;
        [candidates addObject:@{@"w": @(width), @"h": @(height), @"fits": @(fits),
                                @"area": @((double)width * (double)height), @"dim": dimension}];
    }
    if (candidates.count == 0) return nil;

    NSArray<NSDictionary *> *fitting = [candidates filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"fits == YES"]];
    NSArray<NSDictionary *> *pool = fitting.count ? fitting : candidates;
    NSArray<NSDictionary *> *sorted = [pool sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double aa = [a[@"area"] doubleValue], ba = [b[@"area"] doubleValue];
        if (fitting.count) return aa > ba ? NSOrderedAscending : (aa < ba ? NSOrderedDescending : NSOrderedSame);
        return aa < ba ? NSOrderedAscending : (aa > ba ? NSOrderedDescending : NSOrderedSame);
    }];
    NSString *chosenDimension = sorted.firstObject[@"dim"];
    if (chosenDimension.length == 0) return nil;

    NSURLComponents *components = [NSURLComponents componentsWithURL:originalURL resolvingAgainstBaseURL:NO];
    NSMutableArray<NSString *> *rawParts = [[components.percentEncodedPath componentsSeparatedByString:@"/"] mutableCopy];
    if (rawParts.count < 3) return nil;
    rawParts[2] = chosenDimension;
    components.percentEncodedPath = [rawParts componentsJoinedByString:@"/"];
    return components.URL;
}

@interface OpAmpArtworkHandlerProxy : NSObject <WKURLSchemeHandler>
@property (nonatomic, strong) id<WKURLSchemeHandler> target;
@property (nonatomic, strong) NSMapTable<id, OpAmpArtworkTaskProxy *> *taskProxies;
@end

@implementation OpAmpArtworkHandlerProxy
- (instancetype)initWithHandler:(id<WKURLSchemeHandler>)handler {
    self = [super init];
    if (self) {
        _target = handler;
        _taskProxies = [NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}

- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task {
    OpAmpArtworkTaskProxy *proxy = [[OpAmpArtworkTaskProxy alloc] init];
    proxy.target = task;
    proxy.requestID = ++OpAmpNextArtworkRequestID;
    proxy.urlString = task.request.URL.absoluteString;
    proxy.startedAt = CFAbsoluteTimeGetCurrent();
    [self.taskProxies setObject:proxy forKey:task];
    ArtworkLog(@"#%lu START url=%@ headers=%@",
               (unsigned long)proxy.requestID, proxy.urlString, task.request.allHTTPHeaderFields);
    proxy.originalURL = task.request.URL;
    NSString *exact = OpAmpArtworkCachePathForURL(task.request.URL, NULL, NULL);
    NSURL *fallbackURL = OpAmpFallbackArtworkURL(task.request.URL, exact);
    if (fallbackURL) {
        NSMutableURLRequest *request = [task.request mutableCopy];
        request.URL = fallbackURL;
        proxy.effectiveRequest = request;
        proxy.usedCachedFallback = YES;
        ArtworkLog(@"#%lu CACHE-FALLBACK url=%@ -> %@",
                   (unsigned long)proxy.requestID, proxy.urlString, fallbackURL.absoluteString);
    }
    [self.target webView:webView startURLSchemeTask:proxy];
}

- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task {
    OpAmpArtworkTaskProxy *proxy = [self.taskProxies objectForKey:task];
    if (proxy) {
        ArtworkLog(@"#%lu STOP url=%@ elapsed=%.3fs bytes=%lu terminal=%@",
                   (unsigned long)proxy.requestID, proxy.urlString,
                   CFAbsoluteTimeGetCurrent() - proxy.startedAt,
                   (unsigned long)proxy.receivedBytes, proxy.terminal ? @"yes" : @"no");
        [self.target webView:webView stopURLSchemeTask:proxy];
    } else {
        ArtworkLog(@"STOP (untracked) url=%@", task.request.URL.absoluteString);
        [self.target webView:webView stopURLSchemeTask:task];
    }
}
@end

static NSMapTable<id, OpAmpArtworkHandlerProxy *> *OpAmpArtworkHandlerProxies;
static IMP OpAmpOriginalSetURLSchemeHandler;
static void OpAmpSetURLSchemeHandler(WKWebViewConfiguration *self, SEL _cmd,
                                     id<WKURLSchemeHandler> handler,
                                     NSString *urlScheme) {
    if ([urlScheme.lowercaseString isEqualToString:@"artwork"] && handler) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            OpAmpArtworkHandlerProxies = [NSMapTable weakToStrongObjectsMapTable];
        });
        OpAmpArtworkHandlerProxy *proxy = [[OpAmpArtworkHandlerProxy alloc] initWithHandler:handler];
        [OpAmpArtworkHandlerProxies setObject:proxy forKey:self];
        ArtworkLog(@"Registered artwork scheme handler class=%@ wrapper=%@",
                   NSStringFromClass([handler class]), proxy);
        handler = proxy;
    }
    ((void (*)(id, SEL, id<WKURLSchemeHandler>, NSString *))OpAmpOriginalSetURLSchemeHandler)(
        self, _cmd, handler, urlScheme);
}

// OpAmp renders cover art and artist images through WKWebView.  On Intel Macs,
// WebKit's asynchronous large-image decoder can finish decoding an image (so
// naturalWidth/decode() look healthy) while leaving its compositor tile black.
// Keep image decoding synchronous and stop WebKit from retaining offscreen
// tile cohorts or sharing overlapping backing stores.  On macOS 26 an old tile
// cohort can survive a React route/menu transition and be composited as black
// even though the image element and decoded pixels are valid.
@interface WKPreferences (OpAmpArtworkFix)
- (BOOL)_acceleratedDrawingEnabled;
- (void)_setAcceleratedDrawingEnabled:(BOOL)enabled;
- (BOOL)_displayListDrawingEnabled;
- (void)_setDisplayListDrawingEnabled:(BOOL)enabled;
- (BOOL)_largeImageAsyncDecodingEnabled;
- (void)_setLargeImageAsyncDecodingEnabled:(BOOL)enabled;
- (BOOL)_animatedImageAsyncDecodingEnabled;
- (void)_setAnimatedImageAsyncDecodingEnabled:(BOOL)enabled;
- (BOOL)_pageVisibilityBasedProcessSuppressionEnabled;
- (void)_setPageVisibilityBasedProcessSuppressionEnabled:(BOOL)enabled;
@end

static BOOL OpAmpSetWebKitFeature(WKPreferences *preferences, NSString *key, BOOL enabled) {
    Class preferencesClass = NSClassFromString(@"WKPreferences");
    Method featuresMethod = class_getClassMethod(preferencesClass, NSSelectorFromString(@"_features"));
    Method setterMethod = class_getInstanceMethod(preferencesClass, NSSelectorFromString(@"_setEnabled:forFeature:"));
    Method getterMethod = class_getInstanceMethod(preferencesClass, NSSelectorFromString(@"_isEnabledForFeature:"));
    if (!preferences || !featuresMethod || !setterMethod || !getterMethod) {
        OscLog(@"WebKit feature %@ unavailable (features=%d setter=%d getter=%d)",
               key, featuresMethod != NULL, setterMethod != NULL, getterMethod != NULL);
        return NO;
    }

    NSArray *features = ((id (*)(id, SEL))method_getImplementation(featuresMethod))((id)preferencesClass, @selector(_features));
    id target = nil;
    for (id feature in features) {
        @try {
            if ([[feature valueForKey:@"key"] isEqualToString:key]) {
                target = feature;
                break;
            }
        } @catch (__unused NSException *exception) {
        }
    }
    if (!target) {
        OscLog(@"WebKit feature %@ not found", key);
        return NO;
    }

    ((void (*)(id, SEL, BOOL, id))method_getImplementation(setterMethod))(preferences, @selector(_setEnabled:forFeature:), enabled, target);
    BOOL actual = ((BOOL (*)(id, SEL, id))method_getImplementation(getterMethod))(preferences, @selector(_isEnabledForFeature:), target);
    OscLog(@"Configured WebKit feature %@: requested=%@ actual=%@", key, enabled ? @"on" : @"off", actual ? @"on" : @"off");
    return actual == enabled;
}

static BOOL OpAmpSetPrivateBOOLPreference(WKPreferences *preferences,
                                          NSString *setterName,
                                          NSString *getterName) {
    Class preferencesClass = object_getClass(preferences);
    SEL setterSelector = NSSelectorFromString(setterName);
    SEL getterSelector = NSSelectorFromString(getterName);
    Method setterMethod = class_getInstanceMethod(preferencesClass, setterSelector);
    Method getterMethod = class_getInstanceMethod(preferencesClass, getterSelector);
    if (!setterMethod) {
        OscLog(@"WKPreferences setter %@ unavailable", setterName);
        return NO;
    }
    ((void (*)(id, SEL, BOOL))method_getImplementation(setterMethod))(preferences, setterSelector, NO);
    if (!getterMethod) {
        OscLog(@"Configured WKPreferences %@: requested=off actual=unreadable", getterName);
        return YES;
    }
    BOOL actual = ((BOOL (*)(id, SEL))method_getImplementation(getterMethod))(preferences, getterSelector);
    OscLog(@"Configured WKPreferences %@: requested=off actual=%@", getterName, actual ? @"on" : @"off");
    return actual == NO;
}

static void OpAmpConfigureArtworkPreferences(WKPreferences *preferences) {
    if (!preferences) return;

    // Keep decoding synchronous and prevent WebKit from turning an offscreen
    // WebView into a suppressed process whose compositor tiles go stale.
    OpAmpSetPrivateBOOLPreference(preferences, @"_setAcceleratedDrawingEnabled:",
                                  @"_acceleratedDrawingEnabled");
    OpAmpSetPrivateBOOLPreference(preferences, @"_setDisplayListDrawingEnabled:",
                                  @"_displayListDrawingEnabled");
    OpAmpSetPrivateBOOLPreference(preferences, @"_setLargeImageAsyncDecodingEnabled:",
                                  @"_largeImageAsyncDecodingEnabled");
    OpAmpSetPrivateBOOLPreference(preferences, @"_setAnimatedImageAsyncDecodingEnabled:",
                                  @"_animatedImageAsyncDecodingEnabled");
    OpAmpSetPrivateBOOLPreference(preferences, @"_setPageVisibilityBasedProcessSuppressionEnabled:",
                                  @"_pageVisibilityBasedProcessSuppressionEnabled");

    for (NSString *key in @[@"LargeImageAsyncDecodingEnabled",
                            @"AnimatedImageAsyncDecodingEnabled",
                            @"PageVisibilityBasedProcessSuppressionEnabled",
                            @"HiddenPageCSSAnimationSuspensionEnabled",
                            @"HiddenPageDOMTimerThrottlingEnabled"]) {
        OpAmpSetWebKitFeature(preferences, key, NO);
    }
}

static IMP OpAmpOriginalWKWebViewInitWithFrameConfiguration;
static NSUInteger OpAmpDebugWebViewIndex = 0;
static NSHashTable<WKWebView *> *OpAmpObservedWebViews;

static NSHashTable<WKWebView *> *OpAmpGetObservedWebViews(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        OpAmpObservedWebViews = [NSHashTable weakObjectsHashTable];
    });
    return OpAmpObservedWebViews;
}

static void OpAmpRegisterObservedWebView(WKWebView *webView) {
    if (!webView) return;
    NSHashTable<WKWebView *> *views = OpAmpGetObservedWebViews();
    @synchronized (views) {
        [views addObject:webView];
    }
}

static NSArray<WKWebView *> *OpAmpObservedWebViewsSnapshot(void) {
    NSHashTable<WKWebView *> *views = OpAmpGetObservedWebViews();
    @synchronized (views) {
        return [views.allObjects copy];
    }
}
static void OpAmpScheduleArtworkDiagnostics(WKWebView *webView, NSTimeInterval delay);
static void OpAmpValidateArtworkPixels(WKWebView *webView, NSString *rectsJSON);
static void OpAmpInstallDebugCommandBridge(WKWebView *webView);
static id OpAmpWKWebViewInitWithFrameConfiguration(WKWebView *self, SEL _cmd,
                                                   NSRect frame,
                                                   WKWebViewConfiguration *configuration) {
    // The AMD/30-bit software path in WebKit's accelerated drawing pipeline can
    // intermittently composite valid artwork as black. Disable both accelerated
    // drawing and display-list drawing before the web process is created, then
    // reassert after initialization in case WebKit copied or reset preferences.
    OpAmpConfigureArtworkPreferences(configuration.preferences);
    self = ((id (*)(id, SEL, NSRect, WKWebViewConfiguration *))OpAmpOriginalWKWebViewInitWithFrameConfiguration)(self, _cmd, frame, configuration);
    if (self) {
        OpAmpConfigureArtworkPreferences(self.configuration.preferences);
        OpAmpRegisterObservedWebView(self);
        OpAmpInstallDebugCommandBridge(self);
    }
    return self;
}

static void OpAmpInstallDebugCommandBridge(WKWebView *webView) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:@"/tmp/opamp-enhance-debug"]) return;
    NSUInteger index = ++OpAmpDebugWebViewIndex;
    __weak WKWebView *weakWebView = webView;
    __block double lastStamp = 0;
    NSString *commandPath = [NSString stringWithFormat:@"/tmp/opamp-enhance-eval-%lu.js", (unsigned long)index];
    NSString *outputPath = [NSString stringWithFormat:@"/tmp/opamp-enhance-eval-%lu.out", (unsigned long)index];
    OscLog(@"Installed debug command bridge #%lu", (unsigned long)index);
    NSTimer *bridgeTimer = [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer *timer) {
        WKWebView *strongWebView = weakWebView;
        if (!strongWebView || ![[NSFileManager defaultManager] fileExistsAtPath:commandPath]) return;
        NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:commandPath error:nil];
        double stamp = [attributes[NSFileModificationDate] timeIntervalSince1970];
        if (stamp <= lastStamp) return;
        lastStamp = stamp;
        NSString *script = [NSString stringWithContentsOfFile:commandPath encoding:NSUTF8StringEncoding error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:commandPath error:nil];
        if (script.length == 0) return;
        [strongWebView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
            NSString *output = error ? [NSString stringWithFormat:@"ERROR: %@", error.localizedDescription] : [NSString stringWithFormat:@"%@", result];
            [output writeToFile:outputPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            OscLog(@"Debug eval #%lu result: %@", (unsigned long)index, output);
            if (!error && [output hasPrefix:@"{\"__opampValidatePixels\":true,"]) {
                OpAmpValidateArtworkPixels(strongWebView, output);
            }
        }];
    }];
    (void)bridgeTimer;
}

static void OpAmpScheduleArtworkDiagnostics(WKWebView *webView, NSTimeInterval delay) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:@"/tmp/opamp-enhance-debug"]) return;
    __weak WKWebView *weakWebView = webView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        WKWebView *strongWebView = weakWebView;
        if (!strongWebView) return;
        NSString *script = @"JSON.stringify({guard:!!globalThis.__opampArtworkGuard,total:document.images.length,visible:[...document.images].filter(i=>{const r=i.getBoundingClientRect();return r.width>0&&r.height>0&&r.right>0&&r.bottom>0&&r.left<innerWidth&&r.top<innerHeight}).length,complete:[...document.images].filter(i=>i.complete&&i.naturalWidth>0).length,stats:globalThis.__opampArtworkGuard?.stats||null,pending:globalThis.__opampArtworkGuard?.visibleImages?.size||0,viewport:{w:innerWidth,h:innerHeight},rects:[...document.images].map((i,index)=>{const r=i.getBoundingClientRect(),s=getComputedStyle(i);return r.width>=28&&r.height>=28&&i.complete&&i.naturalWidth>0&&r.right>1&&r.bottom>1&&r.left<innerWidth-1&&r.top<innerHeight-1&&s.display!=='none'&&s.visibility!=='hidden'&&Number(s.opacity)>=0.9?{index,x:r.x,y:r.y,w:r.width,h:r.height,cls:String(i.className),natural:i.naturalWidth+'x'+i.naturalHeight}:null}).filter(Boolean)})";
        [strongWebView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
            if (error) { OscLog(@"Artwork DOM diagnostics failed: %@", error.localizedDescription); return; }
            OscLog(@"Artwork DOM diagnostics: %@", result);
            OpAmpValidateArtworkPixels(strongWebView, result);
        }];
    });
}

static void OpAmpValidateArtworkPixels(WKWebView *webView, NSString *diagnosticsJSON) {
    if (![diagnosticsJSON isKindOfClass:NSString.class]) return;
    NSData *data = [(NSString *)diagnosticsJSON dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *diagnostics = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSDictionary *viewport = [diagnostics isKindOfClass:NSDictionary.class] ? diagnostics[@"viewport"] : nil;
    NSArray *rects = [diagnostics isKindOfClass:NSDictionary.class] ? diagnostics[@"rects"] : nil;
    if (![viewport isKindOfClass:NSDictionary.class] || ![rects isKindOfClass:NSArray.class] || rects.count == 0) return;
    double viewportWidth = [viewport[@"w"] doubleValue];
    double viewportHeight = [viewport[@"h"] doubleValue];
    if (viewportWidth <= 0 || viewportHeight <= 0) return;

    WKSnapshotConfiguration *configuration = [[WKSnapshotConfiguration alloc] init];
    configuration.afterScreenUpdates = NO;
    [webView takeSnapshotWithConfiguration:configuration completionHandler:^(NSImage *snapshot, NSError *error) {
        if (error || !snapshot) {
            OscLog(@"Artwork pixel diagnostics snapshot failed: %@", error.localizedDescription ?: @"no image");
            return;
        }
        NSRect proposed = NSMakeRect(0, 0, snapshot.size.width, snapshot.size.height);
        CGImageRef fullImage = [snapshot CGImageForProposedRect:&proposed context:nil hints:nil];
        if (!fullImage) return;
        size_t pixelWidth = CGImageGetWidth(fullImage);
        size_t pixelHeight = CGImageGetHeight(fullImage);
        double scaleX = pixelWidth / viewportWidth;
        double scaleY = pixelHeight / viewportHeight;
        CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
        NSInteger checked = 0;
        NSInteger pureBlack = 0;
        NSMutableArray *suspects = [NSMutableArray array];

        for (NSDictionary *item in rects) {
            double x = [item[@"x"] doubleValue], y = [item[@"y"] doubleValue];
            double w = [item[@"w"] doubleValue], h = [item[@"h"] doubleValue];
            // Inset the sample to avoid rounded corners, borders and tiny overlays.
            double insetX = fmax(3.0, w * 0.18), insetY = fmax(3.0, h * 0.18);
            CGRect pixelRect = CGRectMake((x + insetX) * scaleX, (y + insetY) * scaleY,
                                          fmax(1.0, (w - 2 * insetX) * scaleX),
                                          fmax(1.0, (h - 2 * insetY) * scaleY));
            pixelRect = CGRectIntersection(pixelRect, CGRectMake(0, 0, pixelWidth, pixelHeight));
            if (CGRectIsNull(pixelRect) || pixelRect.size.width < 4 || pixelRect.size.height < 4) continue;
            CGImageRef sampleImage = CGImageCreateWithImageInRect(fullImage, pixelRect);
            if (!sampleImage) continue;
            size_t sw = CGImageGetWidth(sampleImage), sh = CGImageGetHeight(sampleImage);
            uint8_t *bytes = calloc(sw * sh, 4);
            CGContextRef context = bytes ? CGBitmapContextCreate(bytes, sw, sh, 8, sw * 4, colorSpace,
                                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
            if (context) {
                CGContextSetInterpolationQuality(context, kCGInterpolationNone);
                CGContextDrawImage(context, CGRectMake(0, 0, sw, sh), sampleImage);
                uint64_t darkPixels = 0, pixelCount = sw * sh;
                double luminanceSum = 0.0, luminanceSquared = 0.0;
                for (size_t i = 0; i < pixelCount; i++) {
                    uint8_t r = bytes[i * 4], g = bytes[i * 4 + 1], b = bytes[i * 4 + 2];
                    double luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                    luminanceSum += luminance;
                    luminanceSquared += luminance * luminance;
                    if (r < 7 && g < 7 && b < 7) darkPixels++;
                }
                double mean = luminanceSum / pixelCount;
                double variance = fmax(0.0, luminanceSquared / pixelCount - mean * mean);
                BOOL black = (darkPixels * 1000 >= pixelCount * 985) && variance < 2.0;
                checked++;
                if (black) {
                    pureBlack++;
                    if (suspects.count < 8) [suspects addObject:[NSString stringWithFormat:@"#%@ %@ %@ mean=%.1f sd=%.1f", item[@"index"], item[@"cls"], item[@"natural"], mean, sqrt(variance)]];
                }
                CGContextRelease(context);
            }
            free(bytes);
            CGImageRelease(sampleImage);
        }
        OscLog(@"Artwork pixel diagnostics: checked=%ld pureBlack=%ld suspects=%@", (long)checked, (long)pureBlack, suspects);
        CGColorSpaceRelease(colorSpace);
    }];
}

static void OpAmpInstallWebKitArtworkFix(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class webViewClass = NSClassFromString(@"WKWebView");
        SEL selector = @selector(initWithFrame:configuration:);
        Method method = webViewClass ? class_getInstanceMethod(webViewClass, selector) : NULL;
        if (!method) {
            OscLog(@"WKWebView initWithFrame:configuration: was unavailable; artwork preference fix skipped");
            return;
        }
        OpAmpOriginalWKWebViewInitWithFrameConfiguration = method_setImplementation(method, (IMP)OpAmpWKWebViewInitWithFrameConfiguration);
        OscLog(@"Installed synchronous artwork-decoding hook on WKWebView");

        Class configurationClass = NSClassFromString(@"WKWebViewConfiguration");
        SEL handlerSelector = @selector(setURLSchemeHandler:forURLScheme:);
        Method handlerMethod = configurationClass ? class_getInstanceMethod(configurationClass, handlerSelector) : NULL;
        if (handlerMethod) {
            OscLog(@"Kept OpAmp native artwork URL scheme handler untouched");
        } else {
            OscLog(@"WKWebViewConfiguration setURLSchemeHandler:forURLScheme: was unavailable");
        }
    });
}

#pragma mark - Chinese menu localization

static NSString *OscBrandizeMenuTitle(NSString *s);

static NSString *LocalizedMenuTitle(NSString *title) {
    static NSDictionary<NSString *, NSString *> *titles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titles = @{
            @"About OpAmp": @"关于 OpAmp",
            @"Preferences…": @"偏好设置…",
            @"Preferences...": @"偏好设置…",
            @"Settings": @"设置",
            @"Settings…": @"设置…",
            @"Settings...": @"设置…",
            @"Check for Updates": @"检查更新",
            @"Check for Updates…": @"检查更新…",
            @"Check for Updates...": @"检查更新…",
            @"Services": @"服务",
            @"Hide OpAmp": @"隐藏 OpAmp",
            @"Hide Others": @"隐藏其他应用",
            @"Show All": @"显示全部",
            @"Quit OpAmp": @"退出 OpAmp",
            @"File": @"文件",
            @"Edit": @"编辑",
            @"View": @"显示",
            @"Controls": @"播放控制",
            @"Window": @"窗口",
            @"Help": @"帮助",
            @"Close": @"关闭",
            @"Close Window": @"关闭窗口",
            @"New Window": @"新建窗口",
            @"Open": @"打开",
            @"Open…": @"打开…",
            @"Open File…": @"打开文件…",
            @"Add Folder…": @"添加文件夹…",
            @"New Playlist": @"新建播放列表",
            @"New Playlist…": @"新建播放列表…",
            @"New Playlist...": @"新建播放列表…",
            @"Undo": @"撤销",
            @"Redo": @"重做",
            @"Cut": @"剪切",
            @"Copy": @"复制",
            @"Paste": @"粘贴",
            @"Select All": @"全选",
            @"Find": @"查找",
            @"Search": @"搜索",
            @"Search…": @"搜索…",
            @"Reload": @"重新加载",
            @"Minimize": @"最小化",
            @"Zoom": @"缩放",
            @"Bring All to Front": @"将全部窗口置于前台",
            @"Enter Full Screen": @"进入全屏",
            @"Exit Full Screen": @"退出全屏",
            @"Toggle Full Screen": @"切换全屏",
            @"Show Sidebar": @"显示侧栏",
            @"Hide Sidebar": @"隐藏侧栏",
            @"Toggle Sidebar": @"切换侧栏",
            @"Now Playing": @"正在播放",
            @"Up Next": @"接下来播放",
            @"Queue": @"播放队列",
            @"Lyrics": @"歌词",
            @"Show Lyrics": @"显示歌词",
            @"Hide Lyrics": @"隐藏歌词",
            @"Full Player": @"完整播放器",
            @"Flat Player": @"精简播放器",
            @"Mini Player": @"迷你播放器",
            @"Switch to Mini Player": @"切换到迷你播放器",
            @"Switch to Full Player": @"切换到完整播放器",
            @"Switch to Flat Player": @"切换到精简播放器",
            @"Play": @"播放",
            @"Pause": @"暂停",
            @"Play/Pause": @"播放／暂停",
            @"Play / Pause": @"播放／暂停",
            @"Stop": @"停止",
            @"Next Track": @"下一首",
            @"Previous Track": @"上一首",
            @"Next": @"下一首",
            @"Previous": @"上一首",
            @"Shuffle": @"随机播放",
            @"Repeat": @"循环播放",
            @"Volume Up": @"调高音量",
            @"Volume Down": @"调低音量",
            @"Increase Volume": @"调高音量",
            @"Decrease Volume": @"调低音量",
            @"Mute": @"静音",
            @"Unmute": @"取消静音",
            @"Actions": @"操作",
            @"Close All": @"关闭全部",
            @"AutoFill": @"自动填充",
            @"Start Dictation…": @"开始听写…",
            @"Emoji & Symbols": @"表情与符号",
            @"Hide Beat Grid": @"隐藏节拍网格",
            @"Show Beat Grid": @"显示节拍网格",
            @"Go to Current Song": @"前往当前歌曲",
            @"Set Volume to Maximum": @"将音量调到最大",
            @"Set Volume to Minimum": @"将音量调到最小",
            @"Minimize All": @"最小化全部窗口",
            @"Zoom All": @"缩放全部窗口",
            @"Fill": @"填满",
            @"Center": @"居中",
            @"Move & Resize": @"移动与调整大小",
            @"Full Screen Tile": @"全屏平铺",
            @"Remove Window from Set": @"从窗口组移除",
            @"Back": @"返回",
            @"Forward": @"前进",
            @"Player Settings": @"播放器设置",
            @"Audio Settings": @"音频设置",
            @"About": @"关于",
        };
    });
    return title ? OscBrandizeMenuTitle(titles[title] ?: title) : nil;
}

// 宇宙音乐品牌化：菜单标题里的 "OpAmp" 统一替换为品牌名。
static NSString *OscBrandizeMenuTitle(NSString *s) {
    if (!s || s.length == 0) return s;
    if ([s containsString:@"宇宙音乐"]) return s;
    return [s stringByReplacingOccurrencesOfString:@"OpAmp" withString:@"宇宙音乐"];
}

static void TranslateMenu(NSMenu *menu) {
    if (!menu) return;
    menu.title = LocalizedMenuTitle(menu.title);
    for (NSMenuItem *item in menu.itemArray) {
        NSString *translated = LocalizedMenuTitle(item.title);
        if (![translated isEqualToString:item.title]) item.title = translated;
        TranslateMenu(item.submenu);
    }
}

@interface NSMenuItem (OpAmpChineseMenu)
- (void)opampChineseSetTitle:(NSString *)title;
@end

@implementation NSMenuItem (OpAmpChineseMenu)
- (void)opampChineseSetTitle:(NSString *)title {
    [self opampChineseSetTitle:LocalizedMenuTitle(title)];
}
@end

static void InstallChineseMenus(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method original = class_getInstanceMethod(NSMenuItem.class, @selector(setTitle:));
        Method replacement = class_getInstanceMethod(NSMenuItem.class, @selector(opampChineseSetTitle:));
        if (original && replacement) method_exchangeImplementations(original, replacement);
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        for (NSNotificationName notification in @[NSApplicationDidFinishLaunchingNotification,
                                                   NSApplicationDidBecomeActiveNotification]) {
            [center addObserverForName:notification object:nil queue:nil
                            usingBlock:^(__unused NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ TranslateMenu(NSApp.mainMenu); });
            }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ TranslateMenu(NSApp.mainMenu); });
    });
}

#pragma mark - Geometry helpers

typedef struct {
    CGRect iconRectCG;      // Resting Dock icon frame, CG top-left coordinates
    CGRect hitRectCG;       // Region that starts the hover timer
    CGRect keepRectCG;      // Tight region while the panel is visible
    CGRect sustainRectCG;   // Magnified hover footprint used once hovering has started
    CGRect screenRectCG;    // The Dock's screen in CG coordinates
    __unsafe_unretained NSScreen *screen;
    CGFloat magnificationLift; // How far the hovered Dock icon grows toward the screen center
    BOOL fromAX;
    BOOL fromDockSPI;
} OpAmpDockGeometry;

// SkyLight exposes the Dock's actual laid-out bar rectangle to GUI clients even
// without Accessibility permission. We resolve it dynamically and always keep a
// preferences-based fallback for future macOS versions.
static BOOL OscGetDockRectSPI(CGRect *outRect, int *outA, int *outB) {
    static dispatch_once_t once;
    static int (*mainConnection)(void) = NULL;
    static void (*getDockRect)(int, CGRect *, int *, int *) = NULL;
    dispatch_once(&once, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY | RTLD_LOCAL);
        if (!handle) return;
        mainConnection = dlsym(handle, "CGSMainConnectionID");
        getDockRect = dlsym(handle, "SLSGetDockRectWithOrientation");
    });
    if (!mainConnection || !getDockRect) return NO;
    CGRect rect = CGRectZero;
    int a = 0, b = 0;
    getDockRect(mainConnection(), &rect, &a, &b);
    if (!isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
        !isfinite(rect.size.width) || !isfinite(rect.size.height) ||
        rect.size.width < 20.0 || rect.size.height < 20.0) return NO;
    if (outRect) *outRect = rect;
    if (outA) *outA = a;
    if (outB) *outB = b;
    return YES;
}

static CGRect OscScreenRectCG(NSScreen *screen) {
    if (!screen) return CGRectZero;
    NSNumber *number = screen.deviceDescription[@"NSScreenNumber"];
    if (number) return CGDisplayBounds(number.unsignedIntValue);
    NSRect frame = screen.frame;
    return CGRectMake(frame.origin.x, 0, frame.size.width, frame.size.height);
}

static CGRect NSRectFromCGOnScreen(CGRect cgRect, NSScreen *screen) {
    if (!screen) return NSZeroRect;
    CGRect screenCG = OscScreenRectCG(screen);
    NSRect screenNS = screen.frame;
    return NSMakeRect(screenNS.origin.x + (cgRect.origin.x - screenCG.origin.x),
                      screenNS.origin.y + (screenCG.origin.y + screenCG.size.height - CGRectGetMaxY(cgRect)),
                      cgRect.size.width, cgRect.size.height);
}

static CGPoint OscCurrentMouseLocationCG(void) {
    CGEventRef event = CGEventCreate(NULL);
    if (event) {
        CGPoint location = CGEventGetLocation(event);
        CFRelease(event);
        return location;
    }

    // CGEventCreate can fail during session transitions. NSEvent uses global
    // bottom-left coordinates, so convert it through the matching screen.
    NSPoint location = NSEvent.mouseLocation;
    for (NSScreen *screen in NSScreen.screens) {
        if (!NSPointInRect(location, screen.frame)) continue;
        CGRect screenCG = OscScreenRectCG(screen);
        NSRect screenNS = screen.frame;
        return CGPointMake(screenCG.origin.x + (location.x - screenNS.origin.x),
                           screenCG.origin.y + screenCG.size.height -
                           (location.y - screenNS.origin.y));
    }
    return CGPointZero;
}

static double OscClamp(double value, double lower, double upper) {
    return fmax(lower, fmin(upper, value));
}

static NSString *OscStringValue(id value) {
    if ([value isKindOfClass:NSString.class]) return (NSString *)value;
    if ([value isKindOfClass:NSURL.class]) return [(NSURL *)value absoluteString];
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value stringValue];
    return nil;
}

static BOOL OscDoubleValue(id value, double *out) {
    if ([value isKindOfClass:NSNumber.class]) {
        if (out) *out = [(NSNumber *)value doubleValue];
        return YES;
    }
    if ([value isKindOfClass:NSString.class]) {
        NSScanner *scanner = [NSScanner scannerWithString:(NSString *)value];
        double number = 0;
        if ([scanner scanDouble:&number] && scanner.isAtEnd) {
            if (out) *out = number;
            return YES;
        }
    }
    return NO;
}

static id OscSafeValueForKey(id object, NSString *key) {
    if (!object) return nil;
    @try {
        id value = [object valueForKey:key];
        return value == NSNull.null ? nil : value;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *OscFormatTime(double seconds) {
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    NSInteger total = (NSInteger)llround(seconds);
    NSInteger hours = total / 3600;
    NSInteger minutes = (total / 60) % 60;
    NSInteger secs = total % 60;
    if (hours > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hours, (long)minutes, (long)secs];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)minutes, (long)secs];
}

#pragma mark - Drawing views and buttons

@interface OpAmpHoverPanel : NSPanel
@end

@implementation OpAmpHoverPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface OpAmpHoverRootView : NSVisualEffectView
@end

@implementation OpAmpHoverRootView
- (BOOL)isFlipped { return YES; }
@end

@interface OpAmpArtworkView : NSView
@property (nonatomic, strong, readonly) NSImageView *imageView;
@property (nonatomic, strong, readonly) NSImageView *placeholderView;
- (void)setArtworkImage:(NSImage *)image;
@end

@implementation OpAmpArtworkView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        _placeholderView = [[NSImageView alloc] initWithFrame:NSInsetRect(self.bounds, 19, 19)];
        _placeholderView.image = [NSImage imageWithSystemSymbolName:@"music.note" accessibilityDescription:nil];
        NSImageSymbolConfiguration *symbol = [NSImageSymbolConfiguration configurationWithPointSize:30 weight:NSFontWeightMedium];
        _placeholderView.image = [_placeholderView.image imageWithSymbolConfiguration:symbol];
        _placeholderView.contentTintColor = [NSColor colorWithWhite:1 alpha:0.42];
        _placeholderView.imageScaling = NSImageScaleProportionallyDown;
        _placeholderView.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;
        [self addSubview:_placeholderView];

        _imageView = [[NSImageView alloc] initWithFrame:self.bounds];
        _imageView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _imageView.imageScaling = NSImageScaleAxesIndependently;
        _imageView.imageAlignment = NSImageAlignCenter;
        _imageView.wantsLayer = YES;
        _imageView.layer.cornerRadius = 10;
        _imageView.layer.masksToBounds = YES;
        _imageView.hidden = YES;
        [self addSubview:_imageView];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:10 yRadius:10];
    [path addClip];
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.22 green:0.24 blue:0.29 alpha:1.0]
                                                         endingColor:[NSColor colorWithSRGBRed:0.11 green:0.12 blue:0.16 alpha:1.0]];
    [gradient drawInRect:self.bounds angle:-55];
    [[NSColor colorWithWhite:1 alpha:0.10] setStroke];
    path.lineWidth = 1.0;
    [path stroke];
}

- (void)setArtworkImage:(NSImage *)image {
    if (image && image.size.width > 0 && image.size.height > 0) {
        self.imageView.image = image;
        self.imageView.hidden = NO;
        self.placeholderView.hidden = YES;
    } else {
        self.imageView.image = nil;
        self.imageView.hidden = YES;
        self.placeholderView.hidden = NO;
    }
    [self setNeedsDisplay:YES];
}
@end

@interface OpAmpProgressView : NSView
@property (nonatomic) double progress;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, getter=isDragging) BOOL dragging;
@property (nonatomic, getter=isHovered) BOOL hovered;
@property (nonatomic, copy) void (^onPreview)(double progress);
@property (nonatomic, copy) void (^onSeek)(double progress);
@property (nonatomic, strong) NSTrackingArea *hoverTrackingArea;
@end

@implementation OpAmpProgressView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) _enabled = YES;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(__unused NSEvent *)event { return YES; }

- (NSRect)trackRect {
    return NSMakeRect(5.0, floor((self.bounds.size.height - 4.0) / 2.0), MAX(0.0, self.bounds.size.width - 10.0), 4.0);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverTrackingArea) [self removeTrackingArea:self.hoverTrackingArea];
    self.hoverTrackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect)
                                                            owner:self userInfo:nil];
    [self addTrackingArea:self.hoverTrackingArea];
}

- (void)setProgress:(double)progress {
    _progress = OscClamp(progress, 0.0, 1.0);
    [self setNeedsDisplay:YES];
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    if (!enabled) {
        _dragging = NO;
        _hovered = NO;
    }
    [self setNeedsDisplay:YES];
}

- (void)mouseEntered:(__unused NSEvent *)event {
    if (!self.enabled) return;
    self.hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(__unused NSEvent *)event {
    self.hovered = NO;
    [self setNeedsDisplay:YES];
}

- (double)fractionForEvent:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSRect track = [self trackRect];
    if (track.size.width <= 0.5) return 0.0;
    return OscClamp((point.x - track.origin.x) / track.size.width, 0.0, 1.0);
}

- (void)previewFraction:(double)fraction {
    self.progress = fraction;
    if (self.onPreview) self.onPreview(fraction);
}

- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    self.dragging = YES;
    [self previewFraction:[self fractionForEvent:event]];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.dragging) return;
    [self previewFraction:[self fractionForEvent:event]];
}

- (void)mouseUp:(NSEvent *)event {
    if (!self.dragging) return;
    double fraction = [self fractionForEvent:event];
    self.dragging = NO;
    [self previewFraction:fraction];
    if (self.onSeek) self.onSeek(fraction);
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect track = [self trackRect];
    if (CGRectIsEmpty(track)) return;
    CGFloat radius = track.size.height / 2.0;
    CGFloat alpha = self.enabled ? (self.hovered || self.dragging ? 0.27 : 0.18) : 0.10;
    NSBezierPath *trackPath = [NSBezierPath bezierPathWithRoundedRect:track xRadius:radius yRadius:radius];
    [[NSColor colorWithWhite:1 alpha:alpha] setFill];
    [trackPath fill];

    if (self.progress > 0.0001) {
        CGFloat width = MAX(track.size.height, track.size.width * self.progress);
        if (self.progress >= 0.9999) width = track.size.width;
        NSRect fillRect = NSMakeRect(track.origin.x, track.origin.y, MIN(width, track.size.width), track.size.height);
        NSBezierPath *fillPath = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:radius yRadius:radius];
        [[NSColor colorWithSRGBRed:0.36 green:0.64 blue:1.0 alpha:self.enabled ? 1.0 : 0.45] setFill];
        [fillPath fill];
    }

    if (self.enabled) {
        CGFloat knobRadius = self.dragging ? 5.0 : (self.hovered ? 4.0 : 2.6);
        CGFloat centerX = track.origin.x + track.size.width * OscClamp(self.progress, 0.0, 1.0);
        CGFloat centerY = NSMidY(track);
        NSRect knobRect = NSMakeRect(centerX - knobRadius, centerY - knobRadius, knobRadius * 2.0, knobRadius * 2.0);
        NSBezierPath *knob = [NSBezierPath bezierPathWithOvalInRect:knobRect];
        [[NSColor colorWithWhite:1 alpha:self.dragging ? 0.98 : 0.90] setFill];
        [knob fill];
        [[NSColor colorWithSRGBRed:0.36 green:0.64 blue:1.0 alpha:0.85] setStroke];
        knob.lineWidth = 1.0;
        [knob stroke];
    }
}
@end

@interface OpAmpHoverButton : NSButton
@property (nonatomic) CGFloat baseAlpha;
@property (nonatomic, getter=isHovered) BOOL hovered;
@property (nonatomic, getter=isPressedInside) BOOL pressedInside;
@property (nonatomic, strong) NSTrackingArea *hoverTrackingArea;
- (void)applyBackground;
@end

@implementation OpAmpHoverButton
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.bordered = NO;
        self.imagePosition = NSImageOnly;
        self.imageScaling = NSImageScaleProportionallyDown;
        self.focusRingType = NSFocusRingTypeNone;
        self.buttonType = NSButtonTypeMomentaryChange;
        self.wantsLayer = YES;
        self.layer.masksToBounds = YES;
        self.contentTintColor = [NSColor colorWithWhite:1 alpha:0.95];
        _baseAlpha = 0.0;
    }
    return self;
}
- (BOOL)acceptsFirstMouse:(__unused NSEvent *)event { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverTrackingArea) [self removeTrackingArea:self.hoverTrackingArea];
    self.hoverTrackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect)
                                                            owner:self userInfo:nil];
    [self addTrackingArea:self.hoverTrackingArea];
}
- (void)mouseEntered:(__unused NSEvent *)event {
    self.hovered = YES;
    [self applyBackground];
}
- (void)mouseExited:(__unused NSEvent *)event {
    self.hovered = NO;
    [self applyBackground];
}
- (void)mouseDown:(NSEvent *)event {
    self.pressedInside = YES;
    [self applyBackground];
    [super mouseDown:event];
    self.pressedInside = NO;
    [self applyBackground];
}
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alphaValue = enabled ? 1.0 : 0.32;
    [self applyBackground];
}
- (void)applyBackground {
    CGFloat alpha = 0.0;
    if (self.enabled) {
        if (self.pressedInside) alpha = 0.28;
        else if (self.hovered) alpha = MAX(0.19, self.baseAlpha + 0.12);
        else alpha = self.baseAlpha;
    }
    self.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:alpha].CGColor;
}
@end

#pragma mark - Dock hover controller

@interface OpAmpDockHoverController : NSObject
+ (instancetype)sharedController;
- (void)start;
@end

@implementation OpAmpDockHoverController {
    NSPanel *_panel;
    OpAmpArtworkView *_artworkView;
    NSTextField *_titleLabel;
    NSTextField *_artistLabel;
    OpAmpProgressView *_progressView;
    NSTextField *_elapsedLabel;
    NSTextField *_durationLabel;
    OpAmpHoverButton *_previousButton;
    OpAmpHoverButton *_playPauseButton;
    OpAmpHoverButton *_nextButton;

    NSTimer *_mouseTimer;
    OpAmpDockGeometry _geometry;
    BOOL _haveGeometry;
    BOOL _panelVisible;
    BOOL _hoveringIcon;
    BOOL _started;
    NSTimeInterval _hoverBegan;
    NSTimeInterval _hoverExitBegan;
    NSTimeInterval _outsideBegan;
    NSTimeInterval _lastGeometryUpdate;
    NSTimeInterval _lastTrackRefresh;
    NSTimeInterval _lastPanelShow;
    NSTimeInterval _realignGraceUntil;
    NSTimeInterval _geometryTransitionUntil;
    NSTimeInterval _geometryInvalidSince;
    NSUInteger _geometryFailureCount;
    NSTimeInterval _lastAXGeometryUpdate;
    CGRect _previousIconRectCG;
    NSMutableArray<NSDictionary *> *_frontendControlQueue;
    BOOL _webFrontendReady;
    BOOL _frontendControlInFlight;
    NSUInteger _frontendControlGeneration;
    BOOL _readyProbeInFlight;
    NSTimeInterval _lastReadyProbe;

    NSString *_trackKey;
    NSString *_artworkURLString;
    NSString *_displayedTitle;
    NSString *_displayedArtist;
    NSImage *_verifiedArtwork;
    BOOL _displayedHasTrack;
    BOOL _displayedPlaying;
    CGFloat _displayedDuration;
    CGFloat _displayedPosition;
    BOOL _hasKVC;
    NSTimeInterval _lastPositionSampleTime;
    double _lastRawPosition;
    double _lastRawDuration;
    BOOL _lastRawPlaying;
    BOOL _haveRawPosition;

    NSCache<NSString *, NSImage *> *_artworkCache;
    NSURLSession *_artworkSession;
    NSURLSessionDataTask *_artworkTask;
    CGRect _panelRectCG;
    CGRect _bridgeRectCG;
    NSMutableArray<id> *_observers;
    id<NSObject> _activity;
}

+ (instancetype)sharedController {
    static OpAmpDockHoverController *controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ controller = [[OpAmpDockHoverController alloc] init]; });
    return controller;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _artworkCache = [[NSCache alloc] init];
        _artworkCache.countLimit = 16;
        _observers = [NSMutableArray array];
        _frontendControlQueue = [NSMutableArray array];
    }
    return self;
}

- (void)start {
    if (_started) return;
    _started = YES;
    [self buildPanelIfNeeded];

    __weak typeof(self) weakSelf = self;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [_observers addObject:[center addObserverForName:NSApplicationWillTerminateNotification
                                              object:nil queue:nil
                                          usingBlock:^(__unused NSNotification *note) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf stop]; });
    }]];
    [_observers addObject:[center addObserverForName:NSApplicationDidChangeScreenParametersNotification
                                              object:nil queue:nil
                                          usingBlock:^(__unused NSNotification *note) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf screenParametersChanged]; });
    }]];
    [_observers addObject:[center addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification
                                              object:nil queue:nil
                                          usingBlock:^(__unused NSNotification *note) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf hidePanelIfVisible]; });
    }]];

    NSNotificationCenter *workspaceCenter = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSNotificationName name in @[NSWorkspaceDidLaunchApplicationNotification,
                                      NSWorkspaceDidTerminateApplicationNotification]) {
        [_observers addObject:[workspaceCenter addObserverForName:name
                                                           object:nil queue:nil
                                                       usingBlock:^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{
                OpAmpDockHoverController *strongSelf = weakSelf;
                if (strongSelf) [strongSelf refreshGeometryAllowingAccessibility:YES];
            });
        }]];
    }

    [self refreshGeometry];
    _activity = [[NSProcessInfo processInfo]
        beginActivityWithOptions:(NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical)
                          reason:@"OpAmp Dock hover monitor"];
    _mouseTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf tick];
    }];
    _mouseTimer.tolerance = 0.01;
    [[NSRunLoop mainRunLoop] addTimer:_mouseTimer forMode:NSRunLoopCommonModes];
    OscLog(@"started: AXTrusted=%d geometry=%d", AXIsProcessTrusted(), _haveGeometry);
}

- (void)stop {
    [_mouseTimer invalidate];
    _mouseTimer = nil;
    if (_activity) {
        [[NSProcessInfo processInfo] endActivity:_activity];
        _activity = nil;
    }
    [_artworkTask cancel];
    _artworkTask = nil;
    _artworkSession = nil;
    for (id observer in _observers) {
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:observer];
    }
    [_observers removeAllObjects];
    [_panel orderOut:nil];
    _panelVisible = NO;
    _webFrontendReady = NO;
    _readyProbeInFlight = NO;
    [_frontendControlQueue removeAllObjects];
    _frontendControlInFlight = NO;
    _frontendControlGeneration++;
}

#pragma mark Panel construction

- (NSTextField *)labelWithFrame:(NSRect)frame font:(NSFont *)font color:(NSColor *)color {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.frame = frame;
    label.font = font;
    label.textColor = color;
    label.backgroundColor = NSColor.clearColor;
    label.bordered = NO;
    label.editable = NO;
    label.selectable = NO;
    label.drawsBackground = NO;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.cell.truncatesLastVisibleLine = YES;
    label.cell.wraps = NO;
    return label;
}

- (void)buildPanelIfNeeded {
    if (_panel) return;
    NSRect contentRect = NSMakeRect(0, 0, 360, 96);
    _panel = [[OpAmpHoverPanel alloc] initWithContentRect:contentRect
                                         styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                           backing:NSBackingStoreBuffered
                                             defer:YES];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.releasedWhenClosed = NO;
    _panel.movableByWindowBackground = NO;
    _panel.ignoresMouseEvents = NO;
    _panel.acceptsMouseMovedEvents = YES;
    _panel.becomesKeyOnlyIfNeeded = YES;
    _panel.level = NSStatusWindowLevel + 2;
    _panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                 NSWindowCollectionBehaviorFullScreenAuxiliary |
                                 NSWindowCollectionBehaviorIgnoresCycle |
                                 NSWindowCollectionBehaviorStationary);
    _panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _panel.title = @"宇宙音乐";

    OpAmpHoverRootView *root = [[OpAmpHoverRootView alloc] initWithFrame:contentRect];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    root.material = NSVisualEffectMaterialHUDWindow;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.wantsLayer = YES;
    root.layer.cornerRadius = 16;
    root.layer.masksToBounds = YES;
    root.layer.borderWidth = 1.0;
    root.layer.borderColor = [NSColor colorWithWhite:1 alpha:0.14].CGColor;
    _panel.contentView = root;

    _artworkView = [[OpAmpArtworkView alloc] initWithFrame:NSMakeRect(12, 12, 72, 72)];
    [root addSubview:_artworkView];

    _titleLabel = [self labelWithFrame:NSMakeRect(96, 8, 252, 21)
                                 font:[NSFont systemFontOfSize:15 weight:NSFontWeightSemibold]
                                color:[NSColor colorWithWhite:1 alpha:0.96]];
    _titleLabel.stringValue = @"未在播放";
    [root addSubview:_titleLabel];

    _artistLabel = [self labelWithFrame:NSMakeRect(96, 29, 252, 18)
                                   font:[NSFont systemFontOfSize:12 weight:NSFontWeightRegular]
                                  color:[NSColor colorWithWhite:1 alpha:0.66]];
    _artistLabel.stringValue = @"播放歌曲后，此处会显示歌曲信息";
    [root addSubview:_artistLabel];

    _previousButton = [[OpAmpHoverButton alloc] initWithFrame:NSMakeRect(93, 58, 28, 28)];
    _previousButton.layer.cornerRadius = 14;
    _previousButton.target = self;
    _previousButton.action = @selector(previousClicked:);
    [self configureButton:_previousButton symbol:@"backward.end.fill" pointSize:12 tooltip:@"上一首" label:@"上一首"];
    [root addSubview:_previousButton];

    _playPauseButton = [[OpAmpHoverButton alloc] initWithFrame:NSMakeRect(125, 56, 32, 32)];
    _playPauseButton.layer.cornerRadius = 16;
    _playPauseButton.baseAlpha = 0.12;
    _playPauseButton.target = self;
    _playPauseButton.action = @selector(playPauseClicked:);
    [self configureButton:_playPauseButton symbol:@"pause.fill" pointSize:15 tooltip:@"暂停" label:@"暂停"];
    [root addSubview:_playPauseButton];

    _nextButton = [[OpAmpHoverButton alloc] initWithFrame:NSMakeRect(161, 58, 28, 28)];
    _nextButton.layer.cornerRadius = 14;
    _nextButton.target = self;
    _nextButton.action = @selector(nextClicked:);
    [self configureButton:_nextButton symbol:@"forward.end.fill" pointSize:12 tooltip:@"下一首" label:@"下一首"];
    [root addSubview:_nextButton];

    _progressView = [[OpAmpProgressView alloc] initWithFrame:NSMakeRect(193, 58, 160, 14)];
    _progressView.progress = 0;
    _progressView.enabled = NO;
    _progressView.hidden = YES;
    _progressView.toolTip = @"拖动调整播放进度";
    __weak typeof(self) progressSelf = self;
    _progressView.onPreview = ^(double fraction) {
        OpAmpDockHoverController *strongSelf = progressSelf;
        if (!strongSelf) return;
        if (strongSelf->_displayedDuration > 0) {
            strongSelf->_elapsedLabel.stringValue = OscFormatTime(fraction * strongSelf->_displayedDuration);
        }
    };
    _progressView.onSeek = ^(double fraction) {
        OpAmpDockHoverController *strongSelf = progressSelf;
        if (strongSelf) [strongSelf seekToFraction:fraction];
    };
    [root addSubview:_progressView];

    NSFont *timeFont = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular];
    NSColor *timeColor = [NSColor colorWithWhite:1 alpha:0.55];
    _elapsedLabel = [self labelWithFrame:NSMakeRect(198, 72, 60, 14) font:timeFont color:timeColor];
    _elapsedLabel.alignment = NSTextAlignmentLeft;
    _elapsedLabel.stringValue = @"0:00";
    _elapsedLabel.hidden = YES;
    [root addSubview:_elapsedLabel];

    _durationLabel = [self labelWithFrame:NSMakeRect(288, 72, 60, 14) font:timeFont color:timeColor];
    _durationLabel.alignment = NSTextAlignmentRight;
    _durationLabel.stringValue = @"0:00";
    _durationLabel.hidden = YES;
    [root addSubview:_durationLabel];

    [self setControlsEnabled:NO];
}

- (void)configureButton:(OpAmpHoverButton *)button
                 symbol:(NSString *)symbolName
              pointSize:(CGFloat)pointSize
                 tooltip:(NSString *)tooltip
                   label:(NSString *)label {
    NSImage *symbol = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:label];
    NSImageSymbolConfiguration *configuration = [NSImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                               weight:NSFontWeightSemibold];
    symbol = [symbol imageWithSymbolConfiguration:configuration];
    symbol.template = YES;
    button.image = symbol;
    button.toolTip = tooltip;
    [button setAccessibilityLabel:label];
    [button applyBackground];
}

- (void)setControlsEnabled:(BOOL)enabled {
    _previousButton.enabled = enabled;
    _playPauseButton.enabled = enabled;
    _nextButton.enabled = enabled;
}

- (void)setPlayPauseSymbol:(BOOL)playing {
    NSString *symbolName = playing ? @"pause.fill" : @"play.fill";
    NSString *label = playing ? @"暂停" : @"播放";
    NSImage *symbol = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:label];
    NSImageSymbolConfiguration *configuration = [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightSemibold];
    symbol = [symbol imageWithSymbolConfiguration:configuration];
    symbol.template = YES;
    _playPauseButton.image = symbol;
    _playPauseButton.toolTip = label;
    [_playPauseButton setAccessibilityLabel:label];
}

#pragma mark Dock discovery

- (id)dockPreference:(CFStringRef)key {
    return CFBridgingRelease(CFPreferencesCopyAppValue(key, CFSTR("com.apple.dock")));
}

- (NSScreen *)preferredDockScreen {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    NSScreen *fallback = NSScreen.mainScreen ?: screens.firstObject;
    if (screens.count <= 1) return fallback;

    NSRunningApplication *dockApp = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    pid_t dockPID = dockApp.processIdentifier;
    if (!dockPID) return fallback;

    NSArray<NSDictionary *> *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *window in windows) {
        if ([window[(id)kCGWindowOwnerPID] intValue] != dockPID) continue;
        NSInteger layer = [window[(id)kCGWindowLayer] integerValue];
        if (layer < 15 || layer > 30) continue;
        CGRect windowBounds = CGRectZero;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds], &windowBounds);
        for (NSScreen *screen in screens) {
            CGRect screenCG = OscScreenRectCG(screen);
            if (fabs(screenCG.size.width - windowBounds.size.width) <= 3 &&
                fabs(screenCG.size.height - windowBounds.size.height) <= 3) {
                return screen;
            }
        }
    }
    return fallback;
}

- (BOOL)tileMatchesOpAmp:(NSDictionary *)tile {
    NSDictionary *data = tile[@"tile-data"];
    if (![data isKindOfClass:NSDictionary.class]) return NO;
    NSString *bundleID = OscStringValue(data[@"bundle-identifier"]);
    if ([bundleID isEqualToString:NSBundle.mainBundle.bundleIdentifier] ||
        [bundleID isEqualToString:@"com.itsnwa.opamp"]) return YES;
    NSString *label = OscStringValue(data[@"file-label"]);
    if ([label isEqualToString:@"OpAmp"] || [label isEqualToString:@"宇宙音乐"]) return YES;
    NSDictionary *fileData = data[@"file-data"];
    if ([fileData isKindOfClass:NSDictionary.class]) {
        NSString *urlString = OscStringValue(fileData[@"_CFURLString"]);
        if ([urlString containsString:@"/OpAmp.app"] || [urlString containsString:@"/宇宙音乐.app"]) return YES;
    }
    return NO;
}

- (CGFloat)extentForTile:(NSDictionary *)tile itemExtent:(CGFloat)itemExtent separatorExtent:(CGFloat)separatorExtent {
    NSString *type = OscStringValue(tile[@"tile-type"]);
    if ([type isEqualToString:@"spacer-tile"]) return separatorExtent;
    return itemExtent;
}

- (CGRect)magnifiedHoverRectForGeometry:(OpAmpDockGeometry)geometry {
    if (geometry.magnificationLift <= 0.5) return CGRectZero;
    CGRect icon = geometry.iconRectCG;
    CGFloat lift = geometry.magnificationLift;
    NSString *orientation = OscStringValue([self dockPreference:CFSTR("orientation")]) ?: @"bottom";
    if ([orientation isEqualToString:@"left"] || [orientation isEqualToString:@"right"]) {
        CGFloat along = MAX(CGRectGetHeight(icon) + 32.0, CGRectGetHeight(icon) + lift - 20.0);
        CGFloat cross = MAX(CGRectGetWidth(icon), CGRectGetWidth(icon) + lift - 24.0);
        CGFloat x = [orientation isEqualToString:@"left"] ? CGRectGetMinX(icon) : CGRectGetMaxX(icon) - cross;
        return CGRectMake(x, CGRectGetMidY(icon) - along / 2.0, cross, along);
    }
    CGFloat along = MAX(CGRectGetWidth(icon) + 32.0, CGRectGetWidth(icon) + lift - 20.0);
    CGFloat cross = MAX(CGRectGetHeight(icon), CGRectGetHeight(icon) + lift - 24.0);
    CGFloat y = [orientation isEqualToString:@"top"] ? CGRectGetMinY(icon) : CGRectGetMaxY(icon) - cross;
    return CGRectMake(CGRectGetMidX(icon) - along / 2.0, y, along, cross);
}

- (BOOL)computeGeometry:(OpAmpDockGeometry *)geometry {
    if (!geometry) return NO;
    NSScreen *screen = [self preferredDockScreen];
    if (!screen) return NO;
    CGRect screenCG = OscScreenRectCG(screen);

    NSString *orientation = OscStringValue([self dockPreference:CFSTR("orientation")]) ?: @"bottom";
    double tileSize = 64.0;
    if (!OscDoubleValue([self dockPreference:CFSTR("tilesize")], &tileSize) || tileSize < 16) tileSize = 64.0;
    id magnificationValue = [self dockPreference:CFSTR("magnification")];
    BOOL magnification = magnificationValue ? [magnificationValue boolValue] : YES;
    id autoHideValue = [self dockPreference:CFSTR("autohide")];
    BOOL autoHide = autoHideValue ? [autoHideValue boolValue] : NO;
    id showRecentsValue = [self dockPreference:CFSTR("show-recents")];
    BOOL showRecents = showRecentsValue ? [showRecentsValue boolValue] : YES;
    NSArray *persistentApps = [self dockPreference:CFSTR("persistent-apps")];
    NSArray *recentApps = [self dockPreference:CFSTR("recent-apps")];
    NSArray *persistentOthers = [self dockPreference:CFSTR("persistent-others")];
    if (![persistentApps isKindOfClass:NSArray.class]) persistentApps = @[];
    if (![recentApps isKindOfClass:NSArray.class]) recentApps = @[];
    if (![persistentOthers isKindOfClass:NSArray.class]) persistentOthers = @[];

    const CGFloat padding = 8.0;
    const CGFloat edgeGap = 10.0;
    const CGFloat itemExtent = (CGFloat)tileSize + 4.0;
    const CGFloat thickness = (CGFloat)tileSize + 20.0;
    const CGFloat separatorExtent = itemExtent * 0.45;
    double largeSize = 128.0;
    if (!OscDoubleValue([self dockPreference:CFSTR("largesize")], &largeSize) || largeSize < tileSize) largeSize = 128.0;
    const CGFloat magnificationLift = (magnification && largeSize > tileSize) ? (CGFloat)(largeSize - tileSize) : 0.0;

    NSInteger persistentIndex = NSNotFound;
    NSInteger recentIndex = NSNotFound;
    for (NSInteger i = 0; i < (NSInteger)persistentApps.count; i++) {
        if ([self tileMatchesOpAmp:persistentApps[i]]) { persistentIndex = i; break; }
    }
    if (persistentIndex == NSNotFound && showRecents) {
        for (NSInteger i = 0; i < (NSInteger)recentApps.count; i++) {
            if ([self tileMatchesOpAmp:recentApps[i]]) { recentIndex = i; break; }
        }
    }
    if (persistentIndex == NSNotFound && recentIndex == NSNotFound) return NO;

    CGFloat before = itemExtent; // Finder always comes first
    if (persistentIndex != NSNotFound) {
        for (NSInteger i = 0; i < persistentIndex; i++) {
            before += [self extentForTile:persistentApps[i] itemExtent:itemExtent separatorExtent:separatorExtent];
        }
    } else {
        for (NSDictionary *tile in persistentApps) {
            before += [self extentForTile:tile itemExtent:itemExtent separatorExtent:separatorExtent];
        }
        before += separatorExtent;
        for (NSInteger i = 0; i < recentIndex; i++) {
            before += [self extentForTile:recentApps[i] itemExtent:itemExtent separatorExtent:separatorExtent];
        }
    }

    // Fallback width calculation. The live Dock bar rectangle from SkyLight is
    // preferred because it already accounts for running apps, minimized windows,
    // folders and every other dynamic tile that shifts the centered Dock.
    CGFloat total = itemExtent; // Finder
    for (NSDictionary *tile in persistentApps) {
        total += [self extentForTile:tile itemExtent:itemExtent separatorExtent:separatorExtent];
    }
    if (showRecents && recentApps.count > 0) {
        total += separatorExtent;
        for (NSDictionary *tile in recentApps) {
            total += [self extentForTile:tile itemExtent:itemExtent separatorExtent:separatorExtent];
        }
    }
    if (persistentOthers.count > 0) {
        total += separatorExtent;
        for (NSDictionary *tile in persistentOthers) {
            total += [self extentForTile:tile itemExtent:itemExtent separatorExtent:separatorExtent];
        }
    }
    total += itemExtent; // Trash
    CGFloat dockLength = padding * 2.0 + total;

    CGRect dockRectSPI = CGRectZero;
    int slsA = 0, slsB = 0;
    BOOL haveDockRect = OscGetDockRectSPI(&dockRectSPI, &slsA, &slsB) &&
                        CGRectIntersectsRect(dockRectSPI, screenCG);
    BOOL useDockRect = NO;
    if (haveDockRect) {
        if ([orientation isEqualToString:@"left"] || [orientation isEqualToString:@"right"]) {
            useDockRect = CGRectGetHeight(dockRectSPI) > CGRectGetWidth(dockRectSPI) &&
                          CGRectGetHeight(dockRectSPI) <= screenCG.size.height * 1.10;
        } else {
            useDockRect = CGRectGetWidth(dockRectSPI) > CGRectGetHeight(dockRectSPI) &&
                          CGRectGetWidth(dockRectSPI) <= screenCG.size.width * 1.10;
        }
    }

    memset(geometry, 0, sizeof(*geometry));
    geometry->screen = screen;
    geometry->screenRectCG = screenCG;
    geometry->magnificationLift = magnificationLift;
    geometry->fromDockSPI = useDockRect;

    if ([orientation isEqualToString:@"left"]) {
        CGFloat originY = useDockRect ? dockRectSPI.origin.y
                                      : screenCG.origin.y + (screenCG.size.height - dockLength) / 2.0;
        CGFloat iconY = originY + padding + before;
        CGFloat x = screenCG.origin.x + edgeGap;
        geometry->iconRectCG = CGRectMake(x, iconY, thickness, itemExtent);
        geometry->hitRectCG = CGRectInset(geometry->iconRectCG, -4, -6);
        geometry->keepRectCG = CGRectInset(geometry->iconRectCG, -5, -5);
        if (autoHide) {
            CGRect edge = CGRectMake(screenCG.origin.x, iconY - 8, 130, itemExtent + 16);
            geometry->hitRectCG = CGRectUnion(geometry->hitRectCG, edge);
            geometry->keepRectCG = CGRectUnion(geometry->keepRectCG, edge);
        }
    } else if ([orientation isEqualToString:@"right"]) {
        CGFloat originY = useDockRect ? dockRectSPI.origin.y
                                      : screenCG.origin.y + (screenCG.size.height - dockLength) / 2.0;
        CGFloat iconY = originY + padding + before;
        CGFloat x = CGRectGetMaxX(screenCG) - edgeGap - thickness;
        geometry->iconRectCG = CGRectMake(x, iconY, thickness, itemExtent);
        geometry->hitRectCG = CGRectInset(geometry->iconRectCG, -4, -6);
        geometry->keepRectCG = CGRectInset(geometry->iconRectCG, -5, -5);
        if (autoHide) {
            CGRect edge = CGRectMake(CGRectGetMaxX(screenCG) - 130, iconY - 8, 130, itemExtent + 16);
            geometry->hitRectCG = CGRectUnion(geometry->hitRectCG, edge);
            geometry->keepRectCG = CGRectUnion(geometry->keepRectCG, edge);
        }
    } else {
        CGFloat originX = useDockRect ? dockRectSPI.origin.x
                                      : screenCG.origin.x + (screenCG.size.width - dockLength) / 2.0;
        CGFloat iconX = originX + padding + before;
        CGFloat y = CGRectGetMaxY(screenCG) - edgeGap - thickness;
        geometry->iconRectCG = CGRectMake(iconX, y, itemExtent, thickness);
        geometry->hitRectCG = CGRectInset(geometry->iconRectCG, -4, -6);
        geometry->keepRectCG = CGRectInset(geometry->iconRectCG, -5, -5);
        if (autoHide) {
            CGRect edge = CGRectMake(iconX - 8, CGRectGetMaxY(screenCG) - 130, itemExtent + 16, 130);
            geometry->hitRectCG = CGRectUnion(geometry->hitRectCG, edge);
            geometry->keepRectCG = CGRectUnion(geometry->keepRectCG, edge);
        }
    }

    // Dock magnification moves the enlarged icon beyond its resting slot. Keep
    // that larger footprint for sustaining an already-started hover, without
    // widening the initial entry hit-test into adjacent Dock icons.
    geometry->sustainRectCG = CGRectUnion(geometry->hitRectCG, geometry->keepRectCG);
    CGRect magnified = [self magnifiedHoverRectForGeometry:*geometry];
    if (!CGRectIsEmpty(magnified)) {
        geometry->sustainRectCG = CGRectUnion(geometry->sustainRectCG, CGRectInset(magnified, -2, -2));
    }
    geometry->fromAX = NO;
    OscLog(@"geometry: orientation=%@ tile=%.1f item=%.1f icon=(%.1f,%.1f %.1fx%.1f) autoHide=%d mag=%d lift=%.0f spi=%d dockRect=(%.0f,%.0f %.0fx%.0f a=%d b=%d) persistentIndex=%ld",
           orientation, tileSize, itemExtent,
           geometry->iconRectCG.origin.x, geometry->iconRectCG.origin.y,
           geometry->iconRectCG.size.width, geometry->iconRectCG.size.height,
           autoHide, magnification, magnificationLift, useDockRect,
           dockRectSPI.origin.x, dockRectSPI.origin.y, dockRectSPI.size.width, dockRectSPI.size.height,
           slsA, slsB, (long)persistentIndex);
    return YES;
}

static AXUIElementRef OscFindOpAmpDockItem(AXUIElementRef element, int depth) {
    if (!element || depth > 6) return NULL;
    NSString *role = nil;
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, kAXRoleAttribute, &value) == kAXErrorSuccess && value) {
        if (CFGetTypeID(value) == CFStringGetTypeID()) role = CFBridgingRelease(value);
        else CFRelease(value);
    }
    if ([role isEqualToString:@"AXDockItem"]) {
        NSString *title = nil, *description = nil, *subrole = nil;
        value = NULL;
        if (AXUIElementCopyAttributeValue(element, kAXTitleAttribute, &value) == kAXErrorSuccess && value) {
            if (CFGetTypeID(value) == CFStringGetTypeID()) title = CFBridgingRelease(value);
            else CFRelease(value);
        }
        value = NULL;
        if (AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute, &value) == kAXErrorSuccess && value) {
            if (CFGetTypeID(value) == CFStringGetTypeID()) description = CFBridgingRelease(value);
            else CFRelease(value);
        }
        value = NULL;
        if (AXUIElementCopyAttributeValue(element, kAXSubroleAttribute, &value) == kAXErrorSuccess && value) {
            if (CFGetTypeID(value) == CFStringGetTypeID()) subrole = CFBridgingRelease(value);
            else CFRelease(value);
        }
        if ([subrole isEqualToString:@"AXApplicationDockItem"] &&
            ([title isEqualToString:@"OpAmp"] || [description isEqualToString:@"OpAmp"] ||
             [title isEqualToString:@"Opamp"] || [description isEqualToString:@"Opamp"] ||
             [title isEqualToString:@"宇宙音乐"] || [description isEqualToString:@"宇宙音乐"])) {
            return (AXUIElementRef)CFRetain(element);
        }
    }
    CFTypeRef childrenValue = NULL;
    if (AXUIElementCopyAttributeValue(element, kAXChildrenAttribute, &childrenValue) == kAXErrorSuccess && childrenValue) {
        if (CFGetTypeID(childrenValue) == CFArrayGetTypeID()) {
            NSArray *children = (__bridge NSArray *)childrenValue;
            for (id child in children) {
                AXUIElementRef found = OscFindOpAmpDockItem((__bridge AXUIElementRef)child, depth + 1);
                if (found) {
                    CFRelease(childrenValue);
                    return found;
                }
            }
        }
        CFRelease(childrenValue);
    }
    return NULL;
}

- (BOOL)applyAccessibilityGeometry:(OpAmpDockGeometry *)geometry {
    if (!AXIsProcessTrusted()) return NO;
    NSRunningApplication *dockApp = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    pid_t dockPID = dockApp.processIdentifier;
    if (!dockPID) return NO;
    AXUIElementRef appElement = AXUIElementCreateApplication(dockPID);
    if (!appElement) return NO;
    AXUIElementSetMessagingTimeout(appElement, 0.25);
    AXUIElementRef item = OscFindOpAmpDockItem(appElement, 0);
    CFRelease(appElement);
    if (!item) return NO;

    CFTypeRef positionValue = NULL, sizeValue = NULL;
    CGPoint position = CGPointZero;
    CGSize size = CGSizeZero;
    BOOL ok = NO;
    if (AXUIElementCopyAttributeValue(item, kAXPositionAttribute, &positionValue) == kAXErrorSuccess &&
        AXUIElementCopyAttributeValue(item, kAXSizeAttribute, &sizeValue) == kAXErrorSuccess &&
        positionValue && sizeValue &&
        AXValueGetValue((AXValueRef)positionValue, kAXValueCGPointType, &position) &&
        AXValueGetValue((AXValueRef)sizeValue, kAXValueCGSizeType, &size)) {
        ok = (size.width >= 16 && size.height >= 16);
    }
    if (positionValue) CFRelease(positionValue);
    if (sizeValue) CFRelease(sizeValue);
    CFRelease(item);
    if (!ok) return NO;

    CGRect rect = CGRectMake(position.x, position.y, size.width, size.height);
    if (!CGRectIntersectsRect(rect, geometry->screenRectCG)) return NO;

    // Keep the orientation/autoHide flags derived from preferences, but use the exact Dock tile frame.
    // A few pixels of vertical slack cover Dock magnification's moving icon edge.
    geometry->iconRectCG = rect;
    CGRect hit = CGRectInset(rect, -4, -6);
    CGRect keep = CGRectInset(rect, -5, -5);
    // A hidden Dock can have its tile below the screen; cover the edge activation strip as well.
    id autoHideValue = [self dockPreference:CFSTR("autohide")];
    BOOL autoHide = autoHideValue ? [autoHideValue boolValue] : NO;
    if (autoHide) {
        CGRect screenCG = geometry->screenRectCG;
        CGRect edge = CGRectIntersectsRect(rect, CGRectMake(screenCG.origin.x, CGRectGetMaxY(screenCG) - 140, screenCG.size.width, 140))
                          ? CGRectZero
                          : CGRectMake(CGRectGetMidX(rect) - 40, CGRectGetMaxY(screenCG) - 130, 80, 130);
        if (!CGRectIsEmpty(edge)) {
            hit = CGRectUnion(hit, edge);
            keep = CGRectUnion(keep, edge);
        }
    }
    geometry->hitRectCG = hit;
    geometry->keepRectCG = keep;
    geometry->sustainRectCG = CGRectUnion(hit, keep);
    CGRect magnified = [self magnifiedHoverRectForGeometry:*geometry];
    if (!CGRectIsEmpty(magnified)) {
        geometry->sustainRectCG = CGRectUnion(geometry->sustainRectCG, CGRectInset(magnified, -2, -2));
    }
    geometry->fromAX = YES;
    return YES;
}

- (BOOL)iconRectChangedFrom:(CGRect)oldRect to:(CGRect)newRect {
    return fabs(oldRect.origin.x - newRect.origin.x) > 0.75 ||
           fabs(oldRect.origin.y - newRect.origin.y) > 0.75 ||
           fabs(oldRect.size.width - newRect.size.width) > 0.75 ||
           fabs(oldRect.size.height - newRect.size.height) > 0.75;
}

- (void)refreshGeometryAllowingAccessibility:(BOOL)allowAccessibility {
    NSTimeInterval now = CACurrentMediaTime();
    _lastGeometryUpdate = now;
    OpAmpDockGeometry computed;
    if (![self computeGeometry:&computed]) {
        if (_haveGeometry) {
            if (_geometryInvalidSince == 0.0) _geometryInvalidSince = now;
            _geometryFailureCount++;
            if (_geometryFailureCount < 5) return;
        }
        _geometryInvalidSince = 0.0;
        _geometryFailureCount = 0;
        _haveGeometry = NO;
        [self hidePanelIfVisible];
        return;
    }

    BOOL appliedAccessibility = NO;
    if (allowAccessibility && [self applyAccessibilityGeometry:&computed]) {
        appliedAccessibility = YES;
        _lastAXGeometryUpdate = now;
        OscLog(@"using Accessibility Dock geometry: icon=(%.1f,%.1f %.1fx%.1f)",
               computed.iconRectCG.origin.x, computed.iconRectCG.origin.y,
               computed.iconRectCG.size.width, computed.iconRectCG.size.height);
    }

    // If AX was working a moment ago and one query fails while the pointer is
    // on the icon or panel, retain the last exact frame instead of snapping to
    // the estimated fallback (which differs during Dock magnification).
    if (allowAccessibility && !appliedAccessibility && AXIsProcessTrusted() &&
        _haveGeometry && _geometry.fromAX && (_hoveringIcon || _panelVisible) &&
        now - _lastAXGeometryUpdate < 1.2) {
        return;
    }

    _geometryInvalidSince = 0.0;
    _geometryFailureCount = 0;
    BOOL hadGeometry = _haveGeometry;
    OpAmpDockGeometry oldGeometry = _geometry;
    BOOL iconMoved = hadGeometry && [self iconRectChangedFrom:oldGeometry.iconRectCG to:computed.iconRectCG];
    if (hadGeometry && (_hoveringIcon || _panelVisible) && iconMoved) {
        _previousIconRectCG = oldGeometry.iconRectCG;
        _geometryTransitionUntil = now + 0.55;
    }
    if (now < _geometryTransitionUntil && !CGRectIsEmpty(_previousIconRectCG)) {
        computed.hitRectCG = CGRectUnion(computed.hitRectCG,
                                         CGRectInset(_previousIconRectCG, -4, -6));
        computed.keepRectCG = CGRectUnion(computed.keepRectCG,
                                          CGRectInset(_previousIconRectCG, -5, -5));
        computed.sustainRectCG = CGRectUnion(computed.sustainRectCG,
                                             oldGeometry.sustainRectCG);
    }
    _geometry = computed;
    _haveGeometry = YES;

    if (_panelVisible && hadGeometry && iconMoved) {
        CGPoint anchor = [self panelAnchorForGeometry:_geometry];
        CGRect newPanel = [self panelRectForGeometry:_geometry anchorPoint:anchor];
        NSRect newFrame = NSRectFromCGOnScreen(newPanel, _geometry.screen);
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.18;
            context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [[self->_panel animator] setFrame:newFrame display:YES];
        } completionHandler:^{}];
        _panelRectCG = newPanel;
        _bridgeRectCG = [self bridgeRectForGeometry:_geometry panelRect:newPanel];
        _outsideBegan = 0.0;
        _realignGraceUntil = now + 0.26;
        OscLog(@"realigned panel to icon: icon=(%.1f,%.1f) panel=(%.1f,%.1f) anchor=(%.1f,%.1f)",
               computed.iconRectCG.origin.x, computed.iconRectCG.origin.y,
               newPanel.origin.x, newPanel.origin.y, anchor.x, anchor.y);
    }
}

- (void)refreshGeometry {
    [self refreshGeometryAllowingAccessibility:YES];
}

- (void)screenParametersChanged {
    _previousIconRectCG = CGRectZero;
    _geometryTransitionUntil = 0.0;
    [self refreshGeometryAllowingAccessibility:YES];
}

#pragma mark Panel presentation

- (CGPoint)panelAnchorForGeometry:(OpAmpDockGeometry)geometry {
    // Stay directly above the OpAmp icon's Dock slot. Do not follow the pointer
    // inside the icon: Dock's focus magnification moves the enlarged artwork
    // around the pointer, but the floating panel must remain anchored to the icon.
    return CGPointMake(CGRectGetMidX(geometry.iconRectCG), CGRectGetMidY(geometry.iconRectCG));
}

- (CGRect)panelRectForGeometry:(OpAmpDockGeometry)geometry anchorPoint:(CGPoint)anchor {
    const CGFloat panelWidth = 360.0, panelHeight = 96.0;
    const CGFloat gap = 6.0;
    CGRect icon = geometry.iconRectCG;
    CGRect screen = geometry.screenRectCG;
    CGRect panel = CGRectMake(0, 0, panelWidth, panelHeight);
    // The full Dock magnification box includes transparent padding above the visible
    // icon. Reserve 24px of that space so the panel sits just above the visible
    // focus-enlarged icon instead of floating too high.
    CGFloat lift = MAX(0.0, geometry.magnificationLift - 24.0);

    NSString *orientation = OscStringValue([self dockPreference:CFSTR("orientation")]) ?: @"bottom";
    if ([orientation isEqualToString:@"left"]) {
        panel.origin.x = CGRectGetMaxX(icon) + lift + gap;
        panel.origin.y = anchor.y - panelHeight / 2.0;
    } else if ([orientation isEqualToString:@"right"]) {
        panel.origin.x = icon.origin.x - lift - panelWidth - gap;
        panel.origin.y = anchor.y - panelHeight / 2.0;
    } else {
        panel.origin.x = anchor.x - panelWidth / 2.0;
        panel.origin.y = icon.origin.y - lift - panelHeight - gap;
    }
    panel.origin.x = OscClamp(panel.origin.x, screen.origin.x + 8.0, CGRectGetMaxX(screen) - panelWidth - 8.0);
    panel.origin.y = OscClamp(panel.origin.y, screen.origin.y + 8.0, CGRectGetMaxY(screen) - panelHeight - 8.0);
    return panel;
}

- (CGRect)bridgeRectForGeometry:(OpAmpDockGeometry)geometry panelRect:(CGRect)panel {
    CGRect icon = geometry.keepRectCG;
    NSString *orientation = OscStringValue([self dockPreference:CFSTR("orientation")]) ?: @"bottom";
    if ([orientation isEqualToString:@"left"]) {
        CGFloat minY = MIN(panel.origin.y, icon.origin.y);
        CGFloat maxY = MAX(CGRectGetMaxY(panel), CGRectGetMaxY(icon));
        return CGRectMake(CGRectGetMaxX(icon), minY, MAX(0.0, panel.origin.x - CGRectGetMaxX(icon)), maxY - minY);
    }
    if ([orientation isEqualToString:@"right"]) {
        CGFloat minY = MIN(panel.origin.y, icon.origin.y);
        CGFloat maxY = MAX(CGRectGetMaxY(panel), CGRectGetMaxY(icon));
        return CGRectMake(CGRectGetMaxX(panel), minY, MAX(0.0, icon.origin.x - CGRectGetMaxX(panel)), maxY - minY);
    }
    // The vertical bridge lets the cursor travel from the Dock icon to the panel
    // without a flicker, while still hiding promptly if it moves anywhere else.
    CGFloat top = CGRectGetMaxY(panel);
    CGFloat bottom = icon.origin.y + 8.0;
    return CGRectMake(panel.origin.x, top, panel.size.width, MAX(0.0, bottom - top));
}

- (void)showPanelIfStillHovering {
    if (!_haveGeometry || _panelVisible) return;
    // Dock magnification changes the icon's exact AX frame during the hover
    // delay; take one fresh measurement immediately before presenting.
    [self refreshGeometryAllowingAccessibility:YES];
    if (!_haveGeometry) return;
    CGPoint mouse = OscCurrentMouseLocationCG();
    BOOL insideEntry = CGRectContainsPoint(_geometry.hitRectCG, mouse);
    BOOL insideSustain = _hoveringIcon && CGRectContainsPoint(_geometry.sustainRectCG, mouse);
    if (!insideEntry && !insideSustain) return;

    [self buildPanelIfNeeded];
    [self refreshTrackInfo:YES];

    CGPoint anchor = [self panelAnchorForGeometry:_geometry];
    CGRect panelCG = [self panelRectForGeometry:_geometry anchorPoint:anchor];
    NSRect finalFrame = NSRectFromCGOnScreen(panelCG, _geometry.screen);
    NSRect startFrame = finalFrame;
    NSString *orientation = OscStringValue([self dockPreference:CFSTR("orientation")]) ?: @"bottom";
    if ([orientation isEqualToString:@"left"]) startFrame.origin.x -= 10.0;
    else if ([orientation isEqualToString:@"right"]) startFrame.origin.x += 10.0;
    else startFrame.origin.y -= 10.0;

    _panelRectCG = panelCG;
    _bridgeRectCG = [self bridgeRectForGeometry:_geometry panelRect:panelCG];
    _realignGraceUntil = 0.0;
    _panel.alphaValue = 0.0;
    [_panel setFrame:startFrame display:NO];
    [_panel orderFrontRegardless];
    _panelVisible = YES;
    _outsideBegan = 0.0;
    _lastPanelShow = CACurrentMediaTime();
    _lastTrackRefresh = _lastPanelShow;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.24;
        context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [[_panel animator] setAlphaValue:1.0];
        [[_panel animator] setFrame:finalFrame display:YES];
    } completionHandler:^{
        if (self->_panelVisible) self->_panelRectCG = panelCG;
    }];
    OscLog(@"showing panel at CG (%.1f,%.1f %.1fx%.1f) mouse=(%.1f,%.1f)",
           panelCG.origin.x, panelCG.origin.y, panelCG.size.width, panelCG.size.height, mouse.x, mouse.y);
}

- (void)hidePanelIfVisible {
    if (!_panelVisible) return;
    _panelVisible = NO;
    _hoveringIcon = NO;
    _hoverExitBegan = 0.0;
    _outsideBegan = 0.0;
    _realignGraceUntil = 0.0;
    _previousIconRectCG = CGRectZero;
    _geometryTransitionUntil = 0.0;
    NSRect targetFrame = _panel.frame;
    NSString *orientation = OscStringValue([self dockPreference:CFSTR("orientation")]) ?: @"bottom";
    if ([orientation isEqualToString:@"left"]) targetFrame.origin.x -= 6.0;
    else if ([orientation isEqualToString:@"right"]) targetFrame.origin.x += 6.0;
    else targetFrame.origin.y -= 6.0;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.16;
        context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [[self->_panel animator] setAlphaValue:0.0];
        [[self->_panel animator] setFrame:targetFrame display:YES];
    } completionHandler:^{
        if (!self->_panelVisible) [self->_panel orderOut:nil];
    }];
    OscLog(@"hiding panel");
}

#pragma mark Track state and artwork

- (void)setArtwork:(NSImage *)image {
    [self->_artworkView setArtworkImage:image];
}

- (void)loadArtworkFromURLString:(NSString *)urlString forKey:(NSString *)trackKey {
    [self->_artworkTask cancel];
    self->_artworkTask = nil;
    if (urlString.length == 0) {
        [self setArtwork:nil];
        return;
    }
    NSImage *cached = [self->_artworkCache objectForKey:urlString];
    if (cached) {
        [self setArtwork:cached];
        return;
    }
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self setArtwork:nil];
        return;
    }
    [self setArtwork:nil];

    if (!self->_artworkSession) {
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 6.0;
        configuration.timeoutIntervalForResource = 10.0;
        self->_artworkSession = [NSURLSession sessionWithConfiguration:configuration];
    }
    __weak typeof(self) weakSelf = self;
    self->_artworkTask = [self->_artworkSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *response, __unused NSError *error) {
        if (!data.length) return;
        NSImage *image = [[NSImage alloc] initWithData:data];
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf->_artworkCache setObject:image forKey:urlString];
            if ([strongSelf->_trackKey isEqualToString:trackKey]) [strongSelf setArtwork:image];
        });
    }];
    [self->_artworkTask resume];
}

- (void)refreshTrackInfo:(BOOL)force {
    if (!force && _progressView.dragging) return;
    NSDictionary *nowPlaying = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    if (![nowPlaying isKindOfClass:NSDictionary.class]) nowPlaying = nil;

    NSApplication *app = NSApp;
    id kvcTitle = OscSafeValueForKey(app, @"currentTrackName");
    id kvcArtist = OscSafeValueForKey(app, @"currentTrackArtist");
    id kvcAlbum = OscSafeValueForKey(app, @"currentTrackAlbum");
    id kvcState = OscSafeValueForKey(app, @"playerState");
    id kvcDuration = OscSafeValueForKey(app, @"currentTrackDuration");
    id kvcPosition = OscSafeValueForKey(app, @"playerPosition");
    id kvcArtworkURL = OscSafeValueForKey(app, @"currentTrackArtworkUrl");

    if (kvcTitle || kvcState || kvcDuration || kvcPosition) _hasKVC = YES;

    NSString *title = OscStringValue(kvcTitle) ?: OscStringValue(nowPlaying[MPMediaItemPropertyTitle]);
    NSString *artist = OscStringValue(kvcArtist) ?: OscStringValue(nowPlaying[MPMediaItemPropertyArtist]);
    NSString *album = OscStringValue(kvcAlbum) ?: OscStringValue(nowPlaying[MPMediaItemPropertyAlbumTitle]);
    if (title.length == 0) title = nil;
    if (artist.length == 0) artist = nil;
    if (album.length == 0) album = nil;

    NSString *state = [OscStringValue(kvcState) lowercaseString];
    if (![state isEqualToString:@"playing"] && ![state isEqualToString:@"paused"] && ![state isEqualToString:@"stopped"]) {
        NSNumber *rate = [nowPlaying[MPNowPlayingInfoPropertyPlaybackRate] isKindOfClass:NSNumber.class] ? nowPlaying[MPNowPlayingInfoPropertyPlaybackRate] : nil;
        if (title.length == 0) state = @"stopped";
        else if (rate && fabs(rate.doubleValue) < 0.01) state = @"paused";
        else state = @"playing";
    }
    BOOL hasTrack = title.length > 0;
    BOOL playing = [state isEqualToString:@"playing"] && hasTrack;

    double duration = 0.0, position = 0.0;
    double kvcDurationNumber = 0.0, kvcPositionNumber = 0.0;
    if (OscDoubleValue(kvcDuration, &kvcDurationNumber)) duration = kvcDurationNumber;
    else if (OscDoubleValue(nowPlaying[MPMediaItemPropertyPlaybackDuration], &duration)) {}
    if (OscDoubleValue(kvcPosition, &kvcPositionNumber)) position = kvcPositionNumber;
    else if (OscDoubleValue(nowPlaying[MPNowPlayingInfoPropertyElapsedPlaybackTime], &position)) {}
    if (!isfinite(duration) || duration < 0) duration = 0.0;
    if (!isfinite(position) || position < 0) position = 0.0;
    if (duration > 0 && position > duration) position = duration;

    NSTimeInterval now = CACurrentMediaTime();
    if (!_haveRawPosition || fabs(position - _lastRawPosition) > 0.05 || fabs(duration - _lastRawDuration) > 0.05 || playing != _lastRawPlaying) {
        _lastRawPosition = position;
        _lastRawDuration = duration;
        _lastRawPlaying = playing;
        _lastPositionSampleTime = now;
        _haveRawPosition = YES;
    } else if (playing && duration > 0 && now - _lastPositionSampleTime > 0.25) {
        // Keep the progress moving if the app reports position only occasionally.
        double extrapolated = _lastRawPosition + (now - _lastPositionSampleTime);
        if (extrapolated <= duration) position = extrapolated;
    }

    NSString *urlString = OscStringValue(kvcArtworkURL);
    if (urlString.length == 0 && nowPlaying[MPMediaItemPropertyArtwork]) urlString = @"";
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@", title ?: @"", artist ?: @"", album ?: @"", urlString.length ? @(urlString.hash).stringValue : @""];

    BOOL trackChanged = force || ![key isEqualToString:self->_trackKey ?: @""];
    if (trackChanged) {
        self->_trackKey = key;
        self->_artworkURLString = urlString;
        if (!hasTrack) {
            [self setArtwork:nil];
        } else {
            NSImage *image = nil;
            id artwork = nowPlaying[MPMediaItemPropertyArtwork];
            if ([artwork isKindOfClass:MPMediaItemArtwork.class]) {
                @try {
                    image = [(MPMediaItemArtwork *)artwork imageWithSize:NSMakeSize(168, 168)];
                } @catch (__unused NSException *exception) {
                    image = nil;
                }
            }
            if (image && image.size.width > 0 && image.size.height > 0) {
                [self->_artworkTask cancel];
                self->_artworkTask = nil;
                [self setArtwork:image];
            } else if (urlString.length > 0) {
                [self loadArtworkFromURLString:urlString forKey:key];
            } else {
                [self setArtwork:nil];
            }
        }
        OscLog(@"track changed: state=%@ hasTitle=%d hasArtist=%d duration=%.1f position=%.1f kvc=%d hasArtwork=%d urlHost=%@",
               state, title != nil, artist != nil, duration, position, _hasKVC,
               nowPlaying[MPMediaItemPropertyArtwork] != nil,
               [NSURL URLWithString:urlString ?: @""].host ?: @"-");
    }

    self->_displayedTitle = title;
    self->_displayedArtist = artist;
    self->_displayedHasTrack = hasTrack;
    self->_displayedPlaying = playing;
    self->_displayedDuration = (CGFloat)duration;
    self->_displayedPosition = (CGFloat)position;

    _titleLabel.stringValue = hasTrack ? title : @"未在播放";
    _artistLabel.stringValue = hasTrack ? (artist ?: @"未知艺人") : @"播放歌曲后，此处会显示歌曲信息";
    // Before the WebView reports ready, player metadata may still be restoring.
    // Keep the three transport buttons clickable so native control requests can
    // be queued and replayed after startup instead of silently ignored.
    [self setControlsEnabled:hasTrack || !_webFrontendReady];
    [self setPlayPauseSymbol:playing];
    if (duration > 0.0 && hasTrack) {
        _progressView.hidden = NO;
        _progressView.enabled = YES;
        _elapsedLabel.hidden = NO;
        _durationLabel.hidden = NO;
        _progressView.progress = OscClamp(position / duration, 0.0, 1.0);
        _elapsedLabel.stringValue = OscFormatTime(position);
        _durationLabel.stringValue = OscFormatTime(duration);
    } else {
        _progressView.hidden = YES;
        _progressView.enabled = NO;
        _elapsedLabel.hidden = YES;
        _durationLabel.hidden = YES;
    }
    _lastTrackRefresh = now;
}

#pragma mark Playback controls

- (void)seekToFraction:(double)fraction {
    if (!_displayedHasTrack || _displayedDuration <= 0.5) return;
    double clampedFraction = OscClamp(fraction, 0.0, 1.0);
    double target = clampedFraction * _displayedDuration;
    if (_displayedDuration > 1.0) target = MIN(target, _displayedDuration - 0.25);
    target = MAX(0.0, target);

    BOOL setViaKVC = NO;
    @try {
        [NSApp setValue:@(target) forKey:@"playerPosition"];
        setViaKVC = YES;
        OscLog(@"seek to %.2f / %.2f (%.1f%%) via KVC", target, _displayedDuration, clampedFraction * 100.0);
    } @catch (NSException *exception) {
        OscLog(@"seek KVC failed: %@", exception.reason);
    }
    if (!setViaKVC) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *source = [NSString stringWithFormat:@"tell application id \"com.itsnwa.opamp\" to set player position to %.3f", target];
            NSAppleScript *script = [[NSAppleScript alloc] initWithSource:source];
            NSDictionary *errorInfo = nil;
            [script executeAndReturnError:&errorInfo];
            OscLog(@"seek fallback via NSAppleScript target=%.2f error=%@", target, errorInfo ?: @"none");
            dispatch_async(dispatch_get_main_queue(), ^{
                OpAmpDockHoverController *strongSelf = weakSelf;
                if (strongSelf) [strongSelf scheduleTrackRefreshes];
            });
        });
    }

    _displayedPosition = (CGFloat)target;
    _progressView.progress = clampedFraction;
    _elapsedLabel.stringValue = OscFormatTime(target);
    _lastRawPosition = target;
    _lastRawDuration = _displayedDuration;
    _lastRawPlaying = _displayedPlaying;
    _lastPositionSampleTime = CACurrentMediaTime();
    _haveRawPosition = YES;
    [self scheduleTrackRefreshes];
}

- (void)scheduleTrackRefreshes {
    __weak typeof(self) weakSelf = self;
    for (NSNumber *delay in @[@0.10, @0.30, @0.75, @1.30]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            OpAmpDockHoverController *strongSelf = weakSelf;
            if (strongSelf && strongSelf->_panelVisible) [strongSelf refreshTrackInfo:NO];
        });
    }
}

- (void)probeWebFrontendReadiness {
    if (_webFrontendReady || _readyProbeInFlight) return;
    NSArray<WKWebView *> *views = OpAmpObservedWebViewsSnapshot();
    if (views.count == 0) return;
    _readyProbeInFlight = YES;
    _lastReadyProbe = CACurrentMediaTime();
    __block NSUInteger remaining = views.count;
    __weak typeof(self) weakSelf = self;
    for (WKWebView *webView in views) {
        [webView evaluateJavaScript:@"!!globalThis.__opampNativeControlsReady&&typeof globalThis.__opampControlBridge?.command==='function'" completionHandler:^(id result, NSError *error) {
            BOOL ready = !error && [result respondsToSelector:@selector(boolValue)] && [result boolValue];
            void (^finish)(void) = ^{
                OpAmpDockHoverController *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (ready) {
                    [strongSelf markWebFrontendReady];
                    return;
                }
                if (remaining > 0) remaining--;
                if (remaining == 0) strongSelf->_readyProbeInFlight = NO;
            };
            if (NSThread.isMainThread) finish();
            else dispatch_async(dispatch_get_main_queue(), finish);
        }];
    }
}

- (void)markWebFrontendReady {
    if (_webFrontendReady) return;
    _webFrontendReady = YES;
    _readyProbeInFlight = NO;
    OscLog(@"frontend media controls ready; flushing %lu queued command(s)",
           (unsigned long)_frontendControlQueue.count);
    [self drainFrontendControlQueue];
    if (_panelVisible) {
        [self refreshTrackInfo:YES];
        [self scheduleTrackRefreshes];
    }
}

- (void)finishFrontendControlRequest:(BOOL)success {
    if (success) [self scheduleTrackRefreshes];
    _frontendControlInFlight = NO;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf drainFrontendControlQueue];
    });
}

- (void)executeScriptCommand:(NSString *)className fallbackVerb:(NSString *)verb displayName:(NSString *)displayName completion:(void (^)(BOOL success))completion {
    Class commandClass = NSClassFromString(className);
    if (commandClass) {
        @try {
            NSScriptCommand *command = [[commandClass alloc] init];
            id result = [command performDefaultImplementation];
            OscLog(@"control %@ via %@ result=%@", displayName, className, result);
            if (completion) completion(YES);
            return;
        } @catch (NSException *exception) {
            OscLog(@"control %@ direct command failed: %@", displayName, exception.reason);
        }
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *source = [NSString stringWithFormat:@"tell application id \"com.itsnwa.opamp\" to %@", verb];
        NSAppleScript *script = [[NSAppleScript alloc] initWithSource:source];
        NSDictionary *errorInfo = nil;
        [script executeAndReturnError:&errorInfo];
        OscLog(@"control %@ via NSAppleScript error=%@", displayName, errorInfo ?: @"none");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(errorInfo == nil);
        });
    });
}

- (void)fallbackToNativePlayPauseWithDisplayName:(NSString *)displayName {
    OscLog(@"frontend toggle bridge unavailable; falling back to native %@", displayName);
    __weak typeof(self) weakSelf = self;
    [self executeScriptCommand:@"OpAmpPlayPauseCommand"
                  fallbackVerb:@"playpause"
                   displayName:displayName
                    completion:^(BOOL success) {
        OpAmpDockHoverController *strongSelf = weakSelf;
        if (strongSelf) [strongSelf finishFrontendControlRequest:success];
    }];
}

- (void)executeFrontendToggleWithDisplayName:(NSString *)displayName {
    NSArray<WKWebView *> *views = OpAmpObservedWebViewsSnapshot();
    NSString *script = @"(function(){try{const b=globalThis.__opampControlBridge;if(!b||typeof b.command!=='function')return JSON.stringify({ok:false,error:'bridge_unavailable'});return b.command('toggle')}catch(e){return JSON.stringify({ok:false,error:String(e&&e.message||e)})}})()";
    if (views.count == 0) {
        [self fallbackToNativePlayPauseWithDisplayName:displayName];
        return;
    }

    __block NSUInteger remaining = views.count;
    __block BOOL settled = NO;
    NSUInteger generation = _frontendControlGeneration;
    __weak typeof(self) weakSelf = self;
    for (WKWebView *webView in views) {
        [webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (settled) return;
                OpAmpDockHoverController *strongSelf = weakSelf;
                if (!strongSelf || generation != strongSelf->_frontendControlGeneration) {
                    settled = YES;
                    return;
                }

                NSDictionary *response = nil;
                if (!error && [result isKindOfClass:NSDictionary.class]) {
                    response = result;
                } else if (!error && [result isKindOfClass:NSString.class]) {
                    NSData *data = [(NSString *)result dataUsingEncoding:NSUTF8StringEncoding];
                    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                    if ([decoded isKindOfClass:NSDictionary.class]) response = decoded;
                }
                BOOL ok = !error && [response[@"ok"] boolValue] &&
                          [response[@"action"] isEqualToString:@"toggle"];
                if (ok) {
                    settled = YES;
                    OscLog(@"control %@ via frontend bridge status=%@->%@ track=%@->%@ paused=%@",
                           displayName, response[@"statusBefore"] ?: @"?",
                           response[@"statusAfter"] ?: @"?",
                           response[@"trackBefore"] ?: @"-",
                           response[@"trackAfter"] ?: @"-",
                           response[@"startsPaused"] ?: @"?");
                    [strongSelf finishFrontendControlRequest:YES];
                    return;
                }

                if (remaining > 0) remaining--;
                if (remaining == 0) {
                    settled = YES;
                    NSString *reason = response[@"error"] ?: error.localizedDescription ?: @"invalid_response";
                    OscLog(@"control %@ frontend bridge failed: %@", displayName, reason);
                    [strongSelf fallbackToNativePlayPauseWithDisplayName:displayName];
                }
            });
        }];
    }
}

- (void)drainFrontendControlQueue {
    if (!_webFrontendReady || _frontendControlInFlight || _frontendControlQueue.count == 0) return;
    NSDictionary *request = _frontendControlQueue.firstObject;
    [_frontendControlQueue removeObjectAtIndex:0];
    _frontendControlInFlight = YES;
    _frontendControlGeneration++;
    NSString *className = request[@"className"];
    NSString *verb = request[@"verb"];
    NSString *displayName = request[@"displayName"];
    __weak typeof(self) weakSelf = self;
    if ([className isEqualToString:@"OpAmpPlayPauseCommand"]) {
        [self executeFrontendToggleWithDisplayName:displayName];
    } else {
        [self executeScriptCommand:className
                      fallbackVerb:verb
                       displayName:displayName
                        completion:^(BOOL success) {
            OpAmpDockHoverController *strongSelf = weakSelf;
            if (strongSelf) [strongSelf finishFrontendControlRequest:success];
        }];
    }
}

- (void)runScriptCommand:(NSString *)className fallbackVerb:(NSString *)verb displayName:(NSString *)displayName {
    // The Dock panel can appear before the WebView has registered its Tauri
    // event listeners and restored player state. Keep the request and replay it
    // as soon as the frontend reports readiness instead of dropping the click.
    NSDictionary *request = @{@"className": className,
                              @"verb": verb,
                              @"displayName": displayName};
    [_frontendControlQueue addObject:request];
    if (_frontendControlQueue.count > 12) [_frontendControlQueue removeObjectAtIndex:0];
    if (_webFrontendReady) {
        [self drainFrontendControlQueue];
        return;
    }

    OscLog(@"queued control %@ until frontend ready (pending=%lu)",
           displayName, (unsigned long)_frontendControlQueue.count);
    if (!_readyProbeInFlight && CACurrentMediaTime() - _lastReadyProbe >= 0.08) {
        [self probeWebFrontendReadiness];
    }
}

- (void)previousClicked:(__unused id)sender {
    [self runScriptCommand:@"OpAmpPreviousTrackCommand" fallbackVerb:@"previous track" displayName:@"previous"];
}

- (void)playPauseClicked:(__unused id)sender {
    [self runScriptCommand:@"OpAmpPlayPauseCommand" fallbackVerb:@"playpause" displayName:@"play/pause"];
}

- (void)nextClicked:(__unused id)sender {
    [self runScriptCommand:@"OpAmpNextTrackCommand" fallbackVerb:@"next track" displayName:@"next"];
}

#pragma mark Hover state machine

- (void)tick {
    NSTimeInterval now = CACurrentMediaTime();
    if (!_webFrontendReady && !_readyProbeInFlight && now - _lastReadyProbe >= 0.18) {
        [self probeWebFrontendReadiness];
    }
    if (!_haveGeometry) {
        if (now - _lastGeometryUpdate > 0.25) [self refreshGeometry];
        return;
    }

    CGPoint mouse = OscCurrentMouseLocationCG();

    if (!_panelVisible) {
        BOOL nearIcon = CGRectContainsPoint(CGRectInset(_geometry.hitRectCG, -32, -24), mouse);
        // Refresh immediately when the pointer approaches the Dock slot. This
        // avoids acting on an icon frame that may be almost a second old.
        if (!_hoveringIcon && nearIcon && now - _lastGeometryUpdate >= 0.10) {
            [self refreshGeometryAllowingAccessibility:YES];
            nearIcon = CGRectContainsPoint(CGRectInset(_geometry.hitRectCG, -32, -24), mouse);
        }
        NSTimeInterval interval = _hoveringIcon ? 0.12 : (nearIcon ? 0.14 : 0.55);
        if (now - _lastGeometryUpdate >= interval) {
            [self refreshGeometryAllowingAccessibility:YES];
        }
        BOOL insideEntry = CGRectContainsPoint(_geometry.hitRectCG, mouse);
        BOOL insideSustain = _hoveringIcon && CGRectContainsPoint(_geometry.sustainRectCG, mouse);
        BOOL insideIcon = insideEntry || insideSustain;
        if (insideIcon) {
            _hoverExitBegan = 0.0;
            if (!_hoveringIcon) {
                _hoveringIcon = YES;
                _hoverBegan = now;
            } else if (now - _hoverBegan >= 0.30) {
                [self showPanelIfStillHovering];
            }
        } else {
            if (_hoveringIcon) {
                if (_hoverExitBegan == 0.0) {
                    _hoverExitBegan = now;
                } else if (now - _hoverExitBegan >= 0.14) {
                    _hoveringIcon = NO;
                    _hoverBegan = 0.0;
                    _hoverExitBegan = 0.0;
                }
            }
        }
        return;
    }

    // Keep tracking the actual Dock bar and the Accessibility icon frame while
    // the panel is open. The Dock tile includes magnification, running apps,
    // minimized windows and folders, and can move while the pointer rests on it.
    if (now - _lastGeometryUpdate >= 0.20) {
        [self refreshGeometryAllowingAccessibility:YES];
    }
    if (!_panelVisible) return;

    BOOL insideIcon = CGRectContainsPoint(_geometry.keepRectCG, mouse) ||
                      CGRectContainsPoint(_geometry.sustainRectCG, mouse);
    BOOL insidePanel = CGRectContainsPoint(_panelRectCG, mouse);
    BOOL insideBridge = CGRectContainsPoint(_bridgeRectCG, mouse);

    if (insideIcon || insidePanel || insideBridge || _progressView.dragging) {
        _outsideBegan = 0.0;
    } else if (now < _realignGraceUntil) {
        _outsideBegan = 0.0;
    } else if (_outsideBegan == 0.0) {
        _outsideBegan = now;
    } else if (now - _outsideBegan >= 0.12) {
        [self hidePanelIfVisible];
    }

    if (_panelVisible && !_progressView.dragging && now - _lastTrackRefresh >= 0.55) {
        [self refreshTrackInfo:NO];
    }
}

@end

#pragma mark - 主窗口铺满屏幕

// Tauri 会按上一次保存的尺寸恢复窗口；如果那个尺寸来自另一块屏幕，窗口就会有一大部分
// 落在当前屏幕之外，全屏播放面板的内容也会跟着跑到屏幕外。这里在启动时把主窗口铺满它
// 所在屏幕的可见区域，之后只在窗口越界时纠正，不打断用户手动调整尺寸。

static NSWindow *OpAmpFindMainWindow(void) {
    NSWindow *candidate = NSApp.mainWindow ?: NSApp.keyWindow;
    if (candidate && !candidate.isMiniaturized && ![candidate isKindOfClass:[NSPanel class]]) {
        return candidate;
    }
    for (NSWindow *window in NSApp.windows) {
        if (!window.isVisible || window.isMiniaturized) continue;
        if ([window isKindOfClass:[NSPanel class]]) continue;
        return window;
    }
    return nil;
}

static BOOL OpAmpWindowCanBeFitted(NSWindow *window) {
    if (!window || window.isMiniaturized) return NO;
    if ([window isKindOfClass:[NSPanel class]]) return NO;
    if (window.styleMask & NSWindowStyleMaskFullScreen) return NO;
    if (!window.isVisible) return NO;
    return YES;
}

static NSScreen *OpAmpPreferredScreen(void) {
    // 优先使用竖屏（高 > 宽）的屏幕，其次是鼠标所在的屏幕。
    for (NSScreen *screen in NSScreen.screens) {
        NSRect frame = screen.frame;
        if (frame.size.height > frame.size.width) return screen;
    }
    NSPoint mouse = NSEvent.mouseLocation;
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(mouse, screen.frame)) return screen;
    }
    return NSScreen.mainScreen;
}

static void OpAmpFitWindowToItsScreen(NSWindow *window, BOOL force) {
    if (!OpAmpWindowCanBeFitted(window)) return;
    NSScreen *screen = force ? OpAmpPreferredScreen() : (window.screen ?: NSScreen.mainScreen);
    if (!screen) return;
    NSRect visible = screen.visibleFrame;
    if (NSIsEmptyRect(visible)) return;
    NSRect frame = window.frame;
    BOOL overflows = !NSContainsRect(visible, frame);
    if (!force && !overflows) return;
    if (NSEqualRects(frame, visible)) return;
    [window setFrame:visible display:YES animate:NO];
}

static void OpAmpInstallWindowFitting(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 启动后把主窗口铺满其所在屏幕（窗口可能稍晚才创建，因此重试两次）。
        for (NSNumber *delay in @[@1.2, @3.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    NSWindow *window = OpAmpFindMainWindow();
                    if (window) OpAmpFitWindowToItsScreen(window, YES);
                }
            });
        }
        // 之后仅在窗口越出屏幕时纠正。
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidBecomeKeyNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification *note) {
            NSWindow *window = note.object;
            if (![window isKindOfClass:[NSWindow class]]) return;
            OpAmpFitWindowToItsScreen(window, NO);
        }];
    });
}

#pragma mark - Installation

static void StartOpAmpEnhancements(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @autoreleasepool {
#ifndef OPAMP_DISABLE_WINDOW_FIT
            OpAmpInstallWindowFitting();
#endif
#ifndef OPAMP_DISABLE_DOCK_HOVER
            [[OpAmpDockHoverController sharedController] start];
#endif
        }
    });
}

__attribute__((constructor))
static void InstallOpAmpEnhancements(void) {
    @autoreleasepool {
        OpAmpInstallWebKitArtworkFix();
#ifndef OPAMP_DISABLE_CHINESE_MENUS
        InstallChineseMenus();
#endif
        [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ StartOpAmpEnhancements(); });
        }];
        // Also schedule a fallback in case the launch notification was already posted.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            StartOpAmpEnhancements();
        });
    }
}
