#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <signal.h>
#import <unistd.h>

typedef void (*MRRegisterFn)(dispatch_queue_t queue);
typedef void (*MRUnregisterFn)(void);
typedef void (*MRGetInfoFn)(dispatch_queue_t queue, void (^completion)(CFDictionaryRef information));
typedef void (*MRGetClientFn)(dispatch_queue_t queue, void (^completion)(id client));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t queue, void (^completion)(Boolean isPlaying));
typedef CFStringRef (*MRClientGetBundleIdFn)(id client);
typedef Boolean (*MRSendCommandFn)(uint32_t command, CFDictionaryRef options);

static void *gMRHandle = NULL;
static MRRegisterFn gFnRegister = NULL;
static MRGetInfoFn gFnGetInfo = NULL;
static MRGetClientFn gFnGetClient = NULL;
static MRGetIsPlayingFn gFnGetIsPlaying = NULL;
static MRClientGetBundleIdFn gFnGetBundleId = NULL;
static MRSendCommandFn gFnSendCommand = NULL;

static dispatch_queue_t gWorkQueue = NULL;
static NSString *gLastTrackSignature = nil;
static NSString *gLastPayloadHash = nil;
static BOOL gHasArtwork = NO;
static volatile sig_atomic_t gRunning = 1;

static BOOL loadMediaRemote(void) {
    if (gMRHandle != NULL) return YES;
    gMRHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!gMRHandle) {
        fprintf(stderr, "KuLyricMRBridge: failed to dlopen MediaRemote\n");
        return NO;
    }
    gFnRegister = (MRRegisterFn)dlsym(gMRHandle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    gFnGetInfo = (MRGetInfoFn)dlsym(gMRHandle, "MRMediaRemoteGetNowPlayingInfo");
    gFnGetClient = (MRGetClientFn)dlsym(gMRHandle, "MRMediaRemoteGetNowPlayingClient");
    gFnGetIsPlaying = (MRGetIsPlayingFn)dlsym(gMRHandle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    gFnGetBundleId = (MRClientGetBundleIdFn)dlsym(gMRHandle, "MRNowPlayingClientGetBundleIdentifier");
    gFnSendCommand = (MRSendCommandFn)dlsym(gMRHandle, "MRMediaRemoteSendCommand");
    if (!gFnGetInfo || !gFnGetClient || !gFnGetBundleId || !gFnGetIsPlaying) {
        fprintf(stderr, "KuLyricMRBridge: incomplete MediaRemote API\n");
        return NO;
    }
    return YES;
}

// A timed-out callback owns its captured result until it completes. Never read it on timeout.
static NSString *currentBundle(void) {
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    __block NSString *value = @"";
    gFnGetClient(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(id client) {
        CFStringRef bid = client ? gFnGetBundleId(client) : NULL;
        if (bid) value = [(__bridge NSString *)bid copy];
        dispatch_semaphore_signal(ready);
    });
    if (dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 750 * NSEC_PER_MSEC))) return nil;
    return value;
}

static void sendKugouCommand(uint32_t code) {
    if (gFnSendCommand && (code == 2 || code == 4 || code == 5) &&
        [currentBundle() isEqualToString:@"com.kugou.mac.Music"]) {
        gFnSendCommand(code, NULL);
    }
}

static void emitCurrentState(BOOL forceIncludeArtwork, BOOL forceEmit) {
    if (!gFnGetInfo) return;

    dispatch_group_t g = dispatch_group_create();
    __block NSDictionary *info = nil;
    NSString *bundleId = currentBundle();
    if (!bundleId) return;
    __block BOOL isPlaying = NO;

    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);

    dispatch_group_enter(g);
    gFnGetInfo(q, ^(CFDictionaryRef dict) {
        if (dict) info = [(__bridge NSDictionary *)dict copy];
        dispatch_group_leave(g);
    });

    if (gFnGetIsPlaying) {
        dispatch_group_enter(g);
        gFnGetIsPlaying(q, ^(Boolean playing) {
            isPlaying = playing ? YES : NO;
            dispatch_group_leave(g);
        });
    }

    if (dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC))) return;
    if (![bundleId isEqualToString:currentBundle()]) return;
    if (isPlaying && (!bundleId.length || (!info && [bundleId isEqualToString:@"com.kugou.mac.Music"]))) return;

    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"bundleIdentifier"] = bundleId ?: @"";
    out[@"isPlaying"] = @(isPlaying);
    out[@"emittedAt"] = @([[NSDate date] timeIntervalSince1970]);

    NSString *title = @"";
    NSString *artist = @"";
    NSString *album = @"";

    if (info) {
        id vTitle = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
        id vArtist = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
        id vAlbum = info[@"kMRMediaRemoteNowPlayingInfoAlbum"];
        id vDuration = info[@"kMRMediaRemoteNowPlayingInfoDuration"];
        id vElapsed = info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"];
        id vRate = info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];
        id vTs = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];

        if ([vTitle isKindOfClass:[NSString class]]) {
            title = vTitle;
            out[@"title"] = title;
        }
        if ([vArtist isKindOfClass:[NSString class]]) {
            artist = vArtist;
            out[@"artist"] = artist;
        }
        if ([vAlbum isKindOfClass:[NSString class]]) {
            album = vAlbum;
            out[@"album"] = album;
        }
        if ([vDuration isKindOfClass:[NSNumber class]]) out[@"duration"] = vDuration;
        if ([vElapsed isKindOfClass:[NSNumber class]]) out[@"elapsedTime"] = vElapsed;
        if ([vRate isKindOfClass:[NSNumber class]]) out[@"playbackRate"] = vRate;
        if ([vTs isKindOfClass:[NSDate class]]) {
            out[@"timestamp"] = @([(NSDate *)vTs timeIntervalSince1970]);
        }

        NSString *trackSig = [NSString stringWithFormat:@"%@|%@|%@|%@", bundleId ?: @"", title, artist, album];
        BOOL trackChanged = (gLastTrackSignature == nil || ![trackSig isEqualToString:gLastTrackSignature]);

        // Artwork may arrive after the first metadata notification.
        if (trackChanged) gHasArtwork = NO;
        if (forceIncludeArtwork || trackChanged || !gHasArtwork) {
            id vArtwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
            if ([vArtwork isKindOfClass:[NSData class]] && [(NSData *)vArtwork length] > 0 && [(NSData *)vArtwork length] <= 2 * 1024 * 1024) {
                gHasArtwork = YES;
                out[@"artworkBase64"] = [(NSData *)vArtwork base64EncodedStringWithOptions:0];
            }
            gLastTrackSignature = trackSig;
        }
    }

    if (isPlaying && !title.length) {
        if ([bundleId isEqualToString:@"com.kugou.mac.Music"]) return;
        out[@"isPlaying"] = @NO;
    }
    if (!title.length) { gLastTrackSignature = nil; gHasArtwork = NO; }
    NSString *payloadKey = [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@|%@|%@|%@",
                            out[@"bundleIdentifier"] ?: @"",
                            out[@"isPlaying"] ?: @0,
                            out[@"title"] ?: @"",
                            out[@"artist"] ?: @"",
                            out[@"album"] ?: @"",
                            out[@"duration"] ?: @0,
                            out[@"elapsedTime"] ?: @0,
                            out[@"playbackRate"] ?: @0,
                            out[@"timestamp"] ?: @0];

    if (!forceEmit && gLastPayloadHash && [payloadKey isEqualToString:gLastPayloadHash] && out[@"artworkBase64"] == nil) {
        fputs("{\"heartbeat\":true}\n", stdout);
        fflush(stdout);
        return;
    }

    NSError *err = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:&err];
    if (json && !err) {
        gLastPayloadHash = payloadKey;
        fwrite(json.bytes, 1, json.length, stdout);
        fputc('\n', stdout);
        fflush(stdout);
    }
}

static void handleSignal(int sig) {
    (void)sig;
    gRunning = 0;
}

__attribute__((visibility("default")))
void mr_get_once(void) {
    @autoreleasepool {
        if (!loadMediaRemote()) return;
        emitCurrentState(YES, YES);
    }
}

__attribute__((visibility("default")))
void mr_stream(void) {
    @autoreleasepool {
        if (!loadMediaRemote()) _exit(2);
        signal(SIGTERM, handleSignal);
        signal(SIGINT, handleSignal);
        signal(SIGPIPE, handleSignal);

        gWorkQueue = dispatch_queue_create("com.asgard.kulyric.mrbridge", DISPATCH_QUEUE_SERIAL);

        __block BOOL scheduled = NO;
        void (^scheduleEmit)(void) = ^{
            dispatch_async(gWorkQueue, ^{
                if (scheduled) return;
                scheduled = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), gWorkQueue, ^{
                    scheduled = NO;
                    emitCurrentState(NO, NO);
                });
            });
        };

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSArray<NSString *> *names = @[
            @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange"
        ];
        for (NSString *name in names) {
            [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                (void)note;
                scheduleEmit();
            }];
        }

        if (gFnRegister) {
            gFnRegister(gWorkQueue);
        }

        // Emit immediate initial state including artwork
        dispatch_async(gWorkQueue, ^{
            emitCurrentState(YES, YES);
        });

        // Watch stdin in background so if parent app dies or sends commands ("refresh", "cmd:2"), we respond cleanly.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            char buf[256];
            while (gRunning && fgets(buf, sizeof(buf), stdin) != NULL) {
                NSString *line = [[NSString stringWithUTF8String:buf] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if ([line isEqualToString:@"refresh"]) {
                    dispatch_async(gWorkQueue, ^{
                        emitCurrentState(YES, YES);
                    });
                } else if ([line hasPrefix:@"cmd:"]) {
                    int code = [[line substringFromIndex:4] intValue];
                    dispatch_async(gWorkQueue, ^{ sendKugouCommand((uint32_t)code); });
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_MSEC), gWorkQueue, ^{
                        emitCurrentState(NO, YES);
                    });
                } else if ([line isEqualToString:@"quit"]) {
                    gRunning = 0;
                    break;
                }
            }
            // stdin EOF -> parent process exited, terminate cleanly
            gRunning = 0;
            CFRunLoopStop(CFRunLoopGetMain());
        });

        // Reconcile missing seek notifications and send a heartbeat when the snapshot is unchanged.
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gWorkQueue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), 3 * NSEC_PER_SEC, 500 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer, ^{
            if (gRunning) {
                emitCurrentState(NO, NO);
            }
        });
        dispatch_resume(timer);

        while (gRunning) {
            @autoreleasepool {
                [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
            }
        }
        dispatch_source_cancel(timer);
    }
}
