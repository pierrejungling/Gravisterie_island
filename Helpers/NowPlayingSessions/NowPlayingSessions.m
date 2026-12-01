// SPDX-License-Identifier: MIT
//
// Lists every app that has something to play, not only the one the system treats as the player.
// Like mediaremote-adapter, it's loaded by /usr/bin/perl in a child process, since macOS 15.4+ only
// answers Apple processes, and the private MediaRemote framework never loads into the app. It only
// reads: it never sends a command. Prints one line of JSON.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>
#import <objc/message.h>

static id ask(void (^start)(void (^done)(id))) {
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block id result = nil;
    start(^(id value) {
        result = value;
        dispatch_semaphore_signal(semaphore);
    });
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
    return result;
}

static NSString *text(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }

static NSNumber *number(id value) { return [value isKindOfClass:NSNumber.class] ? value : @0; }

/// Seconds since 1970 of the moment the position was read, 0 when unknown.
static NSNumber *moment(id value) {
    return [value isKindOfClass:NSDate.class] ? @([(NSDate *)value timeIntervalSince1970]) : @0;
}

static NSString *property(id object, NSString *key) {
    return [object respondsToSelector:NSSelectorFromString(key)] ? text([object valueForKey:key]) : @"";
}

/// The cover as a small PNG, in base64.
static NSString *thumbnail(NSData *data) {
    if (data.length == 0) return @"";
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return @"";
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @256,
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return @"";
    NSMutableData *output = [NSMutableData data];
    CGImageDestinationRef destination =
        CGImageDestinationCreateWithData((__bridge CFMutableDataRef)output, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(destination, image, NULL);
    CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return [output base64EncodedStringWithOptions:0];
}

typedef void (*GetClients)(dispatch_queue_t, void (^)(NSArray *));
typedef void (*GetClient)(dispatch_queue_t, void (^)(id));

void sessions_list(void) {
    @autoreleasepool {
        void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        GetClients getClients = remote ? (GetClients)dlsym(remote, "MRMediaRemoteGetNowPlayingClients") : NULL;
        GetClient getClient = remote ? (GetClient)dlsym(remote, "MRMediaRemoteGetNowPlayingClient") : NULL;
        Class originClass = NSClassFromString(@"MROrigin");
        Class pathClass = NSClassFromString(@"MRPlayerPath");
        Class requestClass = NSClassFromString(@"MRNowPlayingRequest");
        SEL localOrigin = NSSelectorFromString(@"localOrigin");
        SEL makePath = NSSelectorFromString(@"initWithOrigin:client:player:");
        SEL makeRequest = NSSelectorFromString(@"initWithPlayerPath:");
        SEL askInfo = NSSelectorFromString(@"requestNowPlayingInfoOnQueue:completion:");
        SEL askState = NSSelectorFromString(@"requestPlaybackStateOnQueue:completion:");
        SEL askArtwork = NSSelectorFromString(@"requestNowPlayingItemArtworkOnQueue:completion:");
        if (!getClients || !getClient || ![originClass respondsToSelector:localOrigin] ||
            ![pathClass instancesRespondToSelector:makePath] || ![requestClass instancesRespondToSelector:askInfo] ||
            ![requestClass instancesRespondToSelector:askState]) {
            printf("[]\n");
            fflush(stdout);
            return;
        }
        dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        NSArray *clients = ask(^(void (^done)(id)) { getClients(queue, ^(NSArray *all) { done(all); }); });
        id current = ask(^(void (^done)(id)) { getClient(queue, ^(id client) { done(client); }); });
        NSString *currentID = property(current, @"bundleIdentifier");
        id origin = ((id(*)(id, SEL))objc_msgSend)(originClass, localOrigin);
        NSMutableArray *sessions = [NSMutableArray array];
        for (id client in clients) {
            id path = ((id(*)(id, SEL, id, id, id))objc_msgSend)([pathClass alloc], makePath, origin, client, nil);
            id request = ((id(*)(id, SEL, id))objc_msgSend)([requestClass alloc], makeRequest, path);
            NSDictionary *info = ask(^(void (^done)(id)) {
                ((void(*)(id, SEL, id, id))objc_msgSend)(request, askInfo, queue, ^(id value, id error) { done(value); });
            });
            NSString *title = text(info[@"kMRMediaRemoteNowPlayingInfoTitle"]);
            if (title.length == 0) continue;
            NSNumber *state = ask(^(void (^done)(id)) {
                ((void(*)(id, SEL, id, id))objc_msgSend)(request, askState, queue, ^(unsigned value, id error) { done(@(value)); });
            });
            id artwork = [requestClass instancesRespondToSelector:askArtwork] ? ask(^(void (^done)(id)) {
                ((void(*)(id, SEL, id, id))objc_msgSend)(request, askArtwork, queue, ^(id value, id error) { done(value); });
            }) : nil;
            id cover = [artwork respondsToSelector:NSSelectorFromString(@"imageData")] ? [artwork valueForKey:@"imageData"] : nil;
            NSString *identifier = property(client, @"bundleIdentifier");
            NSString *parent = property(client, @"parentApplicationBundleIdentifier");
            [sessions addObject:@{
                @"id" : identifier,
                @"app" : parent.length ? parent : identifier,
                @"name" : property(client, @"displayName"),
                @"title" : title,
                @"artist" : text(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
                @"playing" : state.unsignedIntValue == 1 ? @YES : @NO,
                @"active" : @([identifier isEqualToString:currentID]),
                @"duration" : number(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
                @"elapsed" : number(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]),
                @"timestamp" : moment(info[@"kMRMediaRemoteNowPlayingInfoTimestamp"]),
                @"rate" : number(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]),
                @"artwork" : [cover isKindOfClass:NSData.class] ? thumbnail(cover) : @"",
            }];
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:sessions options:0 error:nil];
        printf("%.*s\n", (int)json.length, (const char *)json.bytes);
        fflush(stdout);
    }
}
