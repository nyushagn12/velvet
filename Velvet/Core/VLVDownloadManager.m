#import "VLVDownloadManager.h"
#import "VLVCatalog.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVSHA256.h"
#import "VLVState.h"
#include <TargetConditionals.h>

NSString *const VLVDownloadErrorDomain = @"com.hxrizxn.velvet.download";

typedef NS_ENUM(NSInteger, VLVDownloadErrorCode) {
    VLVDownloadErrorNoSource = 1,
    VLVDownloadErrorBusy = 2,
    VLVDownloadErrorChecksumMismatch = 3,
    VLVDownloadErrorImportFailed = 4,
};

@interface VLVDownloadManager () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong, nullable) NSURLSession *session;
@property (nonatomic, strong, nullable) NSURLSessionDownloadTask *task;
@property (nonatomic, copy, nullable) NSString *activeTargetID;
@property (nonatomic, strong, nullable) VLVSimulatorTarget *activeTarget;
@property (nonatomic, copy, nullable) VLVDownloadProgressHandler progressHandler;
@property (nonatomic, copy, nullable) VLVDownloadCompletionHandler completionHandler;
@property (nonatomic, strong, nullable) dispatch_source_t simulationTimer;
@property (nonatomic) double simulatedFraction;
/// YES while the current task was created from resume data.
@property (nonatomic) BOOL resumedFromData;
@end

@implementation VLVDownloadManager

+ (instancetype)shared
{
    static VLVDownloadManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        manager = [[VLVDownloadManager alloc] init];
    });
    return manager;
}

- (BOOL)isDownloading
{
    return self.activeTargetID != nil;
}

/// One session for the whole app. Dropping and invalidating a session deletes
/// the partial file a resume blob depends on, which turns a later resume into a
/// CFNetwork assertion. The `task != self.task` guards already discard callbacks
/// from previous transfers.
- (NSURLSession *)session
{
    if (_session == nil) {
        NSURLSessionConfiguration *configuration =
            [NSURLSessionConfiguration defaultSessionConfiguration];
        configuration.timeoutIntervalForResource = 12 * 60 * 60;
        configuration.timeoutIntervalForRequest = 60;
        // Runtime payloads are multi-gigabyte and checksum-verified: never let a
        // stale HTTP cache answer a download request.
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringCacheData;
        configuration.URLCache = nil;
        _session = [NSURLSession sessionWithConfiguration:configuration
                                                 delegate:self
                                            delegateQueue:nil];
    }
    return _session;
}

#pragma mark - Paths

- (NSString *)payloadPathForTarget:(VLVSimulatorTarget *)target extension:(NSString *)extension
{
    NSString *safeExtension = extension.length > 0 ? extension : @"payload";
    NSString *name = [NSString stringWithFormat:@"%@.%@", target.identifier, safeExtension];
    return [VLVImagesDirectory() stringByAppendingPathComponent:name];
}

- (nullable NSString *)existingPayloadPathForTarget:(VLVSimulatorTarget *)target
{
    VLVImageRecord *record = [[VLVState shared] imageForTarget:target.identifier];
    if (record.payloadPath.length > 0) {
        return record.payloadPath;
    }

    NSArray<NSString *> *contents =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:VLVImagesDirectory() error:NULL];
    for (NSString *name in contents) {
        if ([name hasPrefix:[target.identifier stringByAppendingString:@"."]] &&
            ![name hasSuffix:@".resume"] && ![name hasSuffix:@".part"]) {
            return [VLVImagesDirectory() stringByAppendingPathComponent:name];
        }
    }
    return nil;
}

- (NSString *)resumeDataPathForTarget:(VLVSimulatorTarget *)target
{
    return [VLVImagesDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@.resume", target.identifier]];
}

- (NSString *)resumeMetadataPathForTarget:(VLVSimulatorTarget *)target
{
    return [VLVImagesDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@.resume.source", target.identifier]];
}

/// Resume data embeds the request it was produced from, including host and
/// port. Persisted data can outlive the endpoint it points at (catalog update,
/// different mirror), so only reuse it when the source URL still matches; a
/// stale blob otherwise sends the transfer to a dead server.
- (nullable NSData *)resumeDataForTarget:(VLVSimulatorTarget *)target
{
    NSString *path = [self resumeDataPathForTarget:target];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) {
        return nil;
    }
    NSString *recorded =
        [NSString stringWithContentsOfFile:[self resumeMetadataPathForTarget:target]
                                  encoding:NSUTF8StringEncoding
                                     error:NULL];
    NSString *current = target.sourceURL ?: @"";
    if (recorded == nil || ![recorded isEqualToString:current]) {
        VLVLog(@"Download: discarding resume data for a different source.");
        [self discardResumeDataForTarget:target];
        return nil;
    }
    if (![self resumeDataIsUsable:data]) {
        VLVLog(@"Download: discarding resume data whose partial file is gone.");
        [self discardResumeDataForTarget:target];
        return nil;
    }
    return data;
}

/// Walks a decoded resume blob looking for the partial file it points at. The
/// layout is not documented and differs between releases: older blobs are plain
/// dictionaries, current ones are keyed archives, so search both shapes.
static BOOL VLVFindResumeLocalPath(id node, NSString **foundPath)
{
    if ([node isKindOfClass:[NSDictionary class]]) {
        for (id key in (NSDictionary *)node) {
            if ([key isKindOfClass:[NSString class]] &&
                ([key isEqualToString:@"NSURLSessionResumeInfoLocalPath"] ||
                 [key isEqualToString:@"NSURLSessionResumeInfoTempFileName"])) {
                id value = [(NSDictionary *)node objectForKey:key];
                if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
                    *foundPath = value;
                    return YES;
                }
                if ([value isKindOfClass:[NSURL class]] && [value isFileURL]) {
                    *foundPath = [(NSURL *)value path];
                    return YES;
                }
            }
            if (VLVFindResumeLocalPath([(NSDictionary *)node objectForKey:key], foundPath)) {
                return YES;
            }
        }
        return NO;
    }
    if ([node isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)node) {
            if (VLVFindResumeLocalPath(value, foundPath)) {
                return YES;
            }
        }
    }
    return NO;
}

/// A resume blob points at the partially downloaded file. If that file is gone
/// (app restart, temp cleanup, another download) the blob is unusable, and
/// handing it to NSURLSession aborts the process inside CFNetwork.
- (BOOL)resumeDataIsUsable:(NSData *)data
{
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:NULL];
    // Current blobs are keyed archives: a property list whose root only holds
    // `$archiver`/`$objects`/`$top`. Their keys are not visible until unpacked.
    BOOL archived = [plist isKindOfClass:[NSDictionary class]] &&
                    [(NSDictionary *)plist objectForKey:@"$objects"] != nil;
    if (archived || ![plist isKindOfClass:[NSDictionary class]]) {
        NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSMutableDictionary class],
                                                [NSArray class], [NSMutableArray class], [NSSet class],
                                                [NSString class], [NSMutableString class], [NSURL class],
                                                [NSNumber class], [NSData class], [NSDate class],
                                                [NSURLRequest class], [NSMutableURLRequest class],
                                                [NSUUID class], [NSNull class], nil];
        NSError *decodeError = nil;
        @try {
            plist = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes
                                                       fromData:data
                                                          error:&decodeError];
        } @catch (NSException *exception) {
            plist = nil;
            decodeError = [NSError errorWithDomain:@"VelvetResumeDecode"
                                              code:1
                                          userInfo:@{NSLocalizedDescriptionKey :
                                                         exception.reason ?: exception.name ?: @"exception"}];
        }
        if (plist == nil) {
            // Secure decoding is strict about classes it does not know; the
            // legacy entry point reads the same archive without an allowlist.
            @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                plist = [NSKeyedUnarchiver unarchiveTopLevelObjectWithData:data error:NULL];
#pragma clang diagnostic pop
            } @catch (NSException *exception) {
                plist = nil;
            }
        }
        if (plist == nil) {
            VLVLog(@"Download: resume blob did not decode (%@).",
                   decodeError.localizedDescription ?: @"no error");
        }
    }
    if (plist == nil) {
        // Some releases store a shape we cannot parse. There is nothing to check
        // against, so trust NSURLSession with it: refusing every resume would
        // make a cancelled multi-gigabyte download start from zero.
        VLVLog(@"Download: resume blob is opaque; letting NSURLSession resume it.");
        return YES;
    }
    NSString *localPath = nil;
    if (!VLVFindResumeLocalPath(plist, &localPath) || localPath.length == 0) {
        VLVLog(@"Download: resume blob names no partial file; letting NSURLSession try.");
        return YES;
    }
    if ([localPath hasPrefix:@"file://"]) {
        localPath = [NSURL URLWithString:localPath].path ?: localPath;
    }
    if ([localPath rangeOfString:@"/"].location == NSNotFound) {
        localPath = [NSTemporaryDirectory() stringByAppendingPathComponent:localPath];
    }
    return [[NSFileManager defaultManager] fileExistsAtPath:localPath];
}

- (void)discardResumeDataForTarget:(VLVSimulatorTarget *)target
{
    VLVRemoveItem([self resumeDataPathForTarget:target], NULL);
    VLVRemoveItem([self resumeMetadataPathForTarget:target], NULL);
}

- (void)storeResumeData:(nullable NSData *)data forTarget:(VLVSimulatorTarget *)target
{
    if (data.length == 0) {
        return;
    }
    [data writeToFile:[self resumeDataPathForTarget:target] atomically:YES];
    [(target.sourceURL ?: @"") writeToFile:[self resumeMetadataPathForTarget:target]
                                atomically:YES
                                  encoding:NSUTF8StringEncoding
                                     error:NULL];
}

#pragma mark - Public

- (BOOL)startDownloadForTarget:(VLVSimulatorTarget *)target
                      progress:(nullable VLVDownloadProgressHandler)progress
                    completion:(VLVDownloadCompletionHandler)completion
{
    return [self startDownloadForTarget:target
                              sourceURL:nil
                               progress:progress
                             completion:completion];
}

- (BOOL)startDownloadForTarget:(VLVSimulatorTarget *)target
                     sourceURL:(nullable NSString *)sourceURL
                      progress:(nullable VLVDownloadProgressHandler)progress
                    completion:(VLVDownloadCompletionHandler)completion
{
    if (self.downloading) {
        NSError *error = [NSError errorWithDomain:VLVDownloadErrorDomain
                                             code:VLVDownloadErrorBusy
                                         userInfo:@{NSLocalizedDescriptionKey :
                                                        @"Another download is already running."}];
        completion(nil, error);
        return NO;
    }

    NSString *source = sourceURL.length > 0 ? sourceURL : target.sourceURL;
    BOOL placeholder = [source hasPrefix:@"simulator://"];

#if TARGET_OS_SIMULATOR
    // The simulator build fabricates a placeholder payload when the catalog
    // has no source (the shipped catalog leaves the URLs empty), so the whole
    // flow stays testable without a jailbreak or a real runtime image.
    if (source.length == 0) {
        source = @"simulator://placeholder";
        placeholder = YES;
    }
#endif

    if (source.length == 0) {
        NSError *error = [NSError errorWithDomain:VLVDownloadErrorDomain
                                             code:VLVDownloadErrorNoSource
                                         userInfo:@{NSLocalizedDescriptionKey :
                                                        @"No download source is configured for this target."}];
        completion(nil, error);
        return NO;
    }

    NSURL *url = [NSURL URLWithString:source];
    if (url == nil && !placeholder) {
        NSError *error = [NSError errorWithDomain:VLVDownloadErrorDomain
                                             code:VLVDownloadErrorNoSource
                                         userInfo:@{NSLocalizedDescriptionKey : @"The download URL is invalid."}];
        completion(nil, error);
        return NO;
    }

    self.activeTargetID = target.identifier;
    self.activeTarget = target;
    self.progressHandler = progress;
    self.completionHandler = completion;

    VLVLog(@"Download: starting %@ from %@", target.name, url.host ?: source);

    if (placeholder) {
        [self beginSimulatedDownloadForTarget:target];
        return YES;
    }

    NSData *resumeData = [self resumeDataForTarget:target];
    self.resumedFromData = resumeData.length > 0;
    if (self.resumedFromData) {
        VLVLog(@"Download: resuming previous attempt.");
        @try {
            self.task = [self.session downloadTaskWithResumeData:resumeData];
        } @catch (NSException *exception) {
            VLVLog(@"Download: resume data was rejected (%@); starting over.",
                   exception.reason ?: exception.name);
            [self discardResumeDataForTarget:target];
            self.resumedFromData = NO;
            self.task = nil;
        }
    }
    if (self.task == nil) {
        self.task = [self.session downloadTaskWithURL:url];
    }
    [self.task resume];
    return YES;
}

- (void)cancel
{
    if (self.simulationTimer) {
        dispatch_source_cancel(self.simulationTimer);
        self.simulationTimer = nil;
        VLVLog(@"Download: cancelled.");
        NSError *error = [NSError errorWithDomain:NSURLErrorDomain
                                             code:NSURLErrorCancelled
                                         userInfo:@{NSLocalizedDescriptionKey : @"Download cancelled."}];
        [self finishWithPath:nil error:error];
        return;
    }

    if (self.task == nil) {
        return;
    }

    // Keep the target: finish clears it, but the resume data must still be
    // written and attributed to the download that produced it.
    VLVSimulatorTarget *target = self.activeTarget;
    __weak typeof(self) weakSelf = self;
    [self.task cancelByProducingResumeData:^(NSData *_Nullable resumeData) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil) {
            return;
        }
        [self storeResumeData:resumeData forTarget:target];
        VLVLog(@"Download: cancelled%@.",
               resumeData.length > 0 ? @" (resume data saved)" : @" (nothing to resume)");
        NSError *error = [NSError errorWithDomain:NSURLErrorDomain
                                             code:NSURLErrorCancelled
                                         userInfo:@{NSLocalizedDescriptionKey : @"Download cancelled."}];
        [self finishWithPath:nil error:error];
    }];
}

- (void)finishWithPath:(nullable NSString *)path error:(nullable NSError *)error
{
    VLVDownloadCompletionHandler completion = self.completionHandler;
    self.completionHandler = nil;
    self.progressHandler = nil;
    self.activeTargetID = nil;
    self.activeTarget = nil;
    self.task = nil;
    self.resumedFromData = NO;

    if (completion) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(path, error);
        });
    }
}

#pragma mark - Import

- (nullable NSString *)storeImportedFileAtURL:(NSURL *)url
                                    forTarget:(VLVSimulatorTarget *)target
                                        error:(NSError *_Nullable *_Nullable)error
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *extension = url.pathExtension.length > 0 ? url.pathExtension : @"simruntime";
    NSString *destination = [self payloadPathForTarget:target extension:extension];

    VLVRemoveItem(destination, NULL);

    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:url.path isDirectory:&isDirectory]) {
        if (error) {
            *error = [NSError errorWithDomain:VLVDownloadErrorDomain
                                         code:VLVDownloadErrorImportFailed
                                     userInfo:@{NSLocalizedDescriptionKey : @"The selected file no longer exists."}];
        }
        return nil;
    }

    NSError *copyError = nil;
    BOOL moved = [fm moveItemAtPath:url.path toPath:destination error:&copyError];
    if (!moved) {
        copyError = nil;
        moved = [fm copyItemAtPath:url.path toPath:destination error:&copyError];
    }
    if (!moved) {
        VLVLog(@"Import: failed (%@).", copyError.localizedDescription);
        if (error) {
            *error = copyError;
        }
        return nil;
    }

    VLVLog(@"Import: stored %@ (%@).", destination.lastPathComponent,
           VLVFormatBytes(VLVSizeOfItem(destination)));
    return destination;
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionDownloadTask *)downloadTask
                 didWriteData:(int64_t)bytesWritten
            totalBytesWritten:(int64_t)totalBytesWritten
    totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite
{
    // A previous session can still deliver callbacks after it was replaced;
    // only the task that owns the current completion may report progress.
    if (downloadTask != self.task) {
        return;
    }
    int64_t expected = totalBytesExpectedToWrite;
    if (expected <= 0 && self.activeTarget.expectedSize > 0) {
        expected = self.activeTarget.expectedSize;
    }
    double fraction = expected > 0 ? (double)totalBytesWritten / (double)expected : 0.0;

    VLVDownloadProgressHandler handler = self.progressHandler;
    if (handler) {
        dispatch_async(dispatch_get_main_queue(), ^{
            handler(MIN(fraction, 1.0), totalBytesWritten, expected);
        });
    }
}

- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionDownloadTask *)downloadTask
    didFinishDownloadingToURL:(NSURL *)location
{
    if (downloadTask != self.task) {
        return;
    }
    VLVSimulatorTarget *target = self.activeTarget;
    if (target == nil) {
        return;
    }

    NSString *extension = downloadTask.originalRequest.URL.pathExtension;
    NSString *destination = [self payloadPathForTarget:target
                                             extension:extension.length > 0 ? extension : @"payload"];
    VLVRemoveItem(destination, NULL);

    NSError *moveError = nil;
    if (![[NSFileManager defaultManager] moveItemAtURL:location toURL:[NSURL fileURLWithPath:destination]
                                                 error:&moveError]) {
        [self finishWithPath:nil error:moveError];
        return;
    }

    VLVRemoveItem([self resumeDataPathForTarget:target], NULL);
    VLVRemoveItem([self resumeMetadataPathForTarget:target], NULL);

    if (target.sha256.length > 0) {
        VLVLog(@"Download: verifying SHA-256…");
        NSString *actual = [VLVSHA256 hashOfFileAtPath:destination];
        if (![actual.lowercaseString isEqualToString:target.sha256.lowercaseString]) {
            VLVRemoveItem(destination, NULL);
            NSError *error = [NSError errorWithDomain:VLVDownloadErrorDomain
                                                 code:VLVDownloadErrorChecksumMismatch
                                             userInfo:@{NSLocalizedDescriptionKey :
                                                            @"Checksum mismatch. The download was discarded."}];
            VLVLog(@"Download: checksum mismatch (%@ != %@).", actual, target.sha256);
            [self finishWithPath:nil error:error];
            return;
        }
        VLVLog(@"Download: checksum verified.");
    }

    VLVLog(@"Download: finished %@ (%@).", destination.lastPathComponent,
           VLVFormatBytes(VLVSizeOfItem(destination)));
    [self finishWithPath:destination error:nil];
}

- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(nullable NSError *)error
{
    if (task != self.task || error == nil || self.completionHandler == nil) {
        return;
    }

    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
        return; // cancelByProducingResumeData already reported the cancellation.
    }

    // A resume blob the system cannot actually use fails before any byte
    // arrives. Discard it and download once from scratch.
    if (self.resumedFromData && task.countOfBytesReceived == 0 && self.activeTarget != nil) {
        VLVSimulatorTarget *target = self.activeTarget;
        VLVDownloadProgressHandler progress = self.progressHandler;
        VLVDownloadCompletionHandler completion = self.completionHandler;
        VLVLog(@"Download: resume failed (%@); downloading from scratch.",
               error.localizedDescription);
        self.resumedFromData = NO;
        self.task = nil;
        self.activeTargetID = nil;
        self.activeTarget = nil;
        self.progressHandler = nil;
        self.completionHandler = nil;
        [self discardResumeDataForTarget:target];
        [self startDownloadForTarget:target progress:progress completion:completion];
        return;
    }

    NSData *resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData];
    [self storeResumeData:resumeData forTarget:self.activeTarget];

    VLVLog(@"Download: failed (%@).", error.localizedDescription);
    [self finishWithPath:nil error:error];
}

#pragma mark - Simulator placeholder


- (void)beginSimulatedDownloadForTarget:(VLVSimulatorTarget *)target
{
    // No jailbreak, no real runtime payloads: produce a structurally valid
    // .simruntime so the whole flow can be exercised on a stock simulator.
    self.simulatedFraction = 0.0;
    long long total = target.expectedSize > 0 ? target.expectedSize : 6400000000LL;
    VLVLog(@"Download: simulator mode, generating placeholder runtime.");

    __weak typeof(self) weakSelf = self;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                     dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC, 10 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil || self.completionHandler == nil) {
            if (timer) {
                dispatch_source_cancel(timer);
            }
            return;
        }

        self.simulatedFraction = MIN(1.0, self.simulatedFraction + 0.035);
        long long received = (long long)(self.simulatedFraction * (double)total);
        if (self.progressHandler) {
            self.progressHandler(self.simulatedFraction, received, total);
        }

        if (self.simulatedFraction >= 1.0) {
            dispatch_source_cancel(timer);
            self.simulationTimer = nil;
            [self finishSimulatedDownloadForTarget:target];
        }
    });
    self.simulationTimer = timer;
    dispatch_resume(timer);
}

- (void)finishSimulatedDownloadForTarget:(VLVSimulatorTarget *)target
{
    NSError *error = nil;
    NSString *runtime = [self createPlaceholderRuntimeForTarget:target error:&error];
    if (runtime == nil) {
        [self finishWithPath:nil error:error];
        return;
    }

    VLVLog(@"Download: placeholder runtime ready (%@).", VLVFormatBytes(VLVSizeOfItem(runtime)));
    [self finishWithPath:runtime error:nil];
}

- (nullable NSString *)createPlaceholderRuntimeForTarget:(VLVSimulatorTarget *)target
                                                   error:(NSError *_Nullable *_Nullable)error
{
    NSString *name = [NSString stringWithFormat:@"iOS %@.simruntime", target.version.length ? target.version : @"26.0"];
    NSString *runtime = [VLVImagesDirectory() stringByAppendingPathComponent:name];
    NSString *contents = [runtime stringByAppendingPathComponent:@"Contents"];
    NSString *root = [contents stringByAppendingPathComponent:@"Resources/RuntimeRoot"];

    VLVRemoveItem(runtime, NULL);
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *directory in @[root,
                                  [root stringByAppendingPathComponent:@"System/Library"],
                                  [root stringByAppendingPathComponent:@"Applications"],
                                  [root stringByAppendingPathComponent:@"usr/lib"]]) {
        if (![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:error]) {
            return nil;
        }
    }

    NSDictionary *plist = @{
        @"CFBundleIdentifier" : [NSString stringWithFormat:@"com.apple.CoreSimulator.SimRuntime.iOS-%@",
                                 target.version],
        @"CFBundleName" : name,
        @"CFBundleVersion" : target.version ?: @"26.0",
        @"CFBundlePackageType" : @"SIFR",
        @"DTPlatformName" : @"iphonesimulator",
        @"DTPlatformVersion" : target.version ?: @"26.0",
    };
    if (![plist writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES]) {
        if (error) {
            *error = [NSError errorWithDomain:VLVDownloadErrorDomain
                                         code:VLVDownloadErrorImportFailed
                                     userInfo:@{NSLocalizedDescriptionKey :
                                                    @"Could not write the placeholder runtime."}];
        }
        return nil;
    }
    return runtime;
}

@end
