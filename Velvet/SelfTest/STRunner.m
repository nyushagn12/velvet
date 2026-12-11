#import "STRunner.h"
#import "STHTTPServer.h"

#import <arpa/inet.h>
#import <netinet/in.h>
#import <sys/socket.h>
#include <string.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#import "VLVCatalog.h"
#import "VLVDownloadManager.h"
#import "VLVEngine.h"
#import "VLVBootChain.h"
#import "VLVBooter.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVProcess.h"
#import "VLVSHA256.h"
#import "VLVState.h"
#import "VLVRuntimeInspector.h"
#import "VLVSimulatorHome.h"
#import "VLVZip.h"

@implementation STTestResult
@end

#pragma mark - Test-only access to catalog model setters

// The models expose read-only properties; their setters are implemented by the
// class extension inside VLVCatalog.m, so declaring them here is enough.
@interface VLVSimulatorTarget (STTest)
- (void)setIdentifier:(NSString *)value;
- (void)setName:(NSString *)value;
- (void)setVersion:(NSString *)value;
- (void)setNotes:(NSString *)value;
- (void)setSourceURL:(nullable NSString *)value;
- (void)setSha256:(nullable NSString *)value;
- (void)setExpectedSize:(long long)value;
- (void)setRequiredEngine:(nullable NSString *)value;
- (void)setExperimental:(BOOL)value;
@end

@interface VLVDeviceProfile (STTest)
- (void)setIdentifier:(NSString *)value;
- (void)setName:(NSString *)value;
- (void)setNotes:(NSString *)value;
- (void)setExperimental:(BOOL)value;
@end

static NSString *const STTargetPrefix = @"selftest-";

static NSString *STFailure(BOOL condition, NSString *format, ...)
{
    if (condition) {
        return nil;
    }
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    return message;
}

static NSDictionary *STFixtures(void)
{
    static NSDictionary *fixtures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [[NSBundle mainBundle] URLForResource:@"fixtures" withExtension:@"json"];
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        fixtures = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : @{};
    });
    return fixtures;
}

/// Deterministic 8 MiB payload built at run time: the download tests need a
/// transfer long enough to interrupt, and shipping an 8 MiB blob in the app
/// bundle for that is wasteful.
static NSData *STStreamFixture(void)
{
    static NSData *data;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const NSUInteger size = 8 * 1024 * 1024;
        NSMutableData *blob = [NSMutableData dataWithLength:size];
        uint8_t *bytes = blob.mutableBytes;
        uint64_t state = 0x9E3779B97F4A7C15ULL;
        for (NSUInteger index = 0; index < size; index++) {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            bytes[index] = (uint8_t)(state & 0xFF);
        }
        data = [blob copy];
    });
    return data;
}

static NSString *STStreamSHA256(void)
{
    static NSString *hash;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hash = [VLVSHA256 hashOfData:STStreamFixture()];
    });
    return hash;
}

static NSString *STResourcePath(NSString *name, NSString *extension)
{
    return [[NSBundle mainBundle] pathForResource:name ofType:extension];
}

static NSString *STScratchDirectory(NSString *name)
{
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    VLVRemoveItem(path, NULL);
    VLVEnsureDirectory(path, NULL);
    return path;
}

@interface STRunner ()
@property (nonatomic, strong) STHTTPServer *server;
@property (nonatomic, strong) NSDate *suiteStarted;
@end

@implementation STRunner

+ (void)runAllWithCompletion:(void (^)(NSArray<STTestResult *> *results))completion
{
    STRunner *runner = [[STRunner alloc] init];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<STTestResult *> *results = [runner runAll];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(results);
        });
    });
}

- (NSArray<STTestResult *> *)runAll
{
    NSMutableArray<STTestResult *> *results = [NSMutableArray array];
    self.suiteStarted = [NSDate date];

    // DIAGNOSTIC: prove the app is alive until it is not, and whether the main
    // thread is still servicing the queue.
    dispatch_source_t beat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                    dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(beat, DISPATCH_TIME_NOW, 500ull * NSEC_PER_MSEC, 0);
    dispatch_source_set_event_handler(beat, ^{
        VLVLog(@"[beat] background %.1fs", -self.suiteStarted.timeIntervalSinceNow);
        dispatch_async(dispatch_get_main_queue(), ^{
            VLVLog(@"[beat] main %.1fs", -self.suiteStarted.timeIntervalSinceNow);
        });
    });
    dispatch_resume(beat);

    // DIAGNOSTIC: idle with no child process at all.
    [results addObject:[self run:@"Idle probe" block:^NSString *{
        VLVLog(@"[idle] start, no child process");
        [NSThread sleepForTimeInterval:8];
        VLVLog(@"[idle] done");
        return nil;
    }]];
    [results addObject:[self run:@"Spawn matrix" block:^NSString *{
        return [self testSpawnMatrix];
    }]];

    [results addObject:[self run:@"Paths and byte formatting" block:^NSString *{
        return [self testPaths];
    }]];
    [results addObject:[self run:@"SHA-256 known vectors" block:^NSString *{
        return [self testSHA256];
    }]];
    [results addObject:[self run:@"State store round-trip" block:^NSString *{
        return [self testState];
    }]];
    [results addObject:[self run:@"Process capture" block:^NSString *{
        return [self testProcess];
    }]];
    [results addObject:[self run:@"ZIP extraction" block:^NSString *{
        return [self testZipExtraction];
    }]];
    [results addObject:[self run:@"ZIP path traversal rejected" block:^NSString *{
        return [self testZipTraversal];
    }]];
    [results addObject:[self run:@"HTTP download with checksum" block:^NSString *{
        return [self testDownload];
    }]];
    [results addObject:[self run:@"HTTP download checksum mismatch" block:^NSString *{
        return [self testDownloadChecksum];
    }]];
    [results addObject:[self run:@"HTTP download resume" block:^NSString *{
        return [self testDownloadResume];
    }]];
    [results addObject:[self run:@"Stale resume data is ignored" block:^NSString *{
        return [self testResumeDataGuard];
    }]];
    [results addObject:[self run:@"Engine prepares directory payload" block:^NSString *{
        return [self testEngineDirectory];
    }]];
    [results addObject:[self run:@"Engine prepares ZIP payload" block:^NSString *{
        return [self testEngineZip];
    }]];
    [results addObject:[self run:@"Engine rejects .dmg payload" block:^NSString *{
        return [self testEngineRejectsDMG];
    }]];
    [results addObject:[self run:@"Engine target gating" block:^NSString *{
        return [self testEngineGating];
    }]];
    [results addObject:[self run:@"Runtime inspection" block:^NSString *{
        return [self testRuntimeInspection];
    }]];
    [results addObject:[self run:@"Simulated device home" block:^NSString *{
        return [self testDeviceHome];
    }]];
    [results addObject:[self run:@"Boot chain lifecycle" block:^NSString *{
        return [self testBootChain];
    }]];
    [results addObject:[self run:@"Boot contract and missing helper" block:^NSString *{
        return [self testBootContract];
    }]];

    dispatch_source_cancel(beat);
    [self.server stop];
    self.server = nil;

    return results;
}

- (STTestResult *)run:(NSString *)name block:(NSString * (^)(void))block
{
    STTestResult *result = [[STTestResult alloc] init];
    result.name = name;
    NSDate *started = [NSDate date];
    @autoreleasepool {
        result.detail = block();
    }
    if (result.detail == nil) {
        result.status = STStatusPass;
        result.detail = @"passed";
    } else if ([result.detail hasPrefix:@"SKIP: "]) {
        result.status = STStatusSkip;
        result.detail = [result.detail substringFromIndex:6];
    } else {
        result.status = STStatusFail;
    }
    result.duration = -[started timeIntervalSinceNow];
    VLVLog(@"[self-test] %@: %@", name, result.detail);
    VLVLog(@"[self-test] elapsed %.2fs", -self.suiteStarted.timeIntervalSinceNow);
    return result;
}

#pragma mark - Helpers

- (VLVSimulatorTarget *)targetWithID:(NSString *)identifier
                                 name:(NSString *)name
                                source:(nullable NSString *)source
                              checksum:(nullable NSString *)checksum
                                 size:(long long)size
{
    VLVSimulatorTarget *target = [[VLVSimulatorTarget alloc] init];
    [target setIdentifier:identifier];
    [target setName:name];
    [target setVersion:@"26.0"];
    [target setNotes:@"self-test target"];
    [target setSourceURL:source];
    [target setSha256:checksum];
    [target setExpectedSize:size];
    [target setRequiredEngine:nil];
    [target setExperimental:NO];
    return target;
}

- (VLVDeviceProfile *)profileWithID:(NSString *)identifier name:(NSString *)name
{
    VLVDeviceProfile *profile = [[VLVDeviceProfile alloc] init];
    [profile setIdentifier:identifier];
    [profile setName:name];
    [profile setNotes:@"self-test profile"];
    [profile setExperimental:NO];
    return profile;
}

/// Raw TCP reachability check, so a failed download can distinguish "the
/// listener is not accepting" from a URLSession-level problem.
/// Removes any payload, part file or resume data a previous run left for the
/// target, so every download test starts from an empty slate.
- (void)clearArtifactsForTargetID:(NSString *)identifier
{
    NSString *directory = VLVImagesDirectory();
    NSArray<NSString *> *names =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL];
    for (NSString *name in names) {
        if ([name hasPrefix:[identifier stringByAppendingString:@"."]]) {
            VLVRemoveItem([directory stringByAppendingPathComponent:name], NULL);
        }
    }
}

- (nullable NSString *)probeServerPort:(NSUInteger)port
{
    if (port == 0) {
        return @"no port";
    }
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return [NSString stringWithFormat:@"socket: %s", strerror(errno)];
    }
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons((uint16_t)port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int result = connect(fd, (struct sockaddr *)&address, sizeof(address));
    int failure = errno;
    close(fd);
    if (result != 0) {
        return [NSString stringWithFormat:@"connect: %s", strerror(failure)];
    }
    return nil;
}

- (BOOL)startServerServingResources:(NSError *_Nullable *_Nullable)error
{
    // Every download test gets a fresh listener: a session that reuses one
    // socket queue can inherit a stalled connection from the previous test.
    [self.server stop];
    self.server = nil;
    STHTTPServer *server = [[STHTTPServer alloc] init];
    NSString *root = STScratchDirectory(@"selftest-server");
    if (![STStreamFixture() writeToFile:[root stringByAppendingPathComponent:@"stream.bin"]
                               options:NSDataWritingAtomic
                                 error:error]) {
        return NO;
    }
    if (![server startWithDirectory:root error:error]) {
        return NO;
    }
    self.server = server;

    NSString *probe = [self probeServerPort:server.port];
    if (probe != nil && error) {
        *error = [NSError errorWithDomain:@"com.hxrizxn.velvet.selftest"
                                     code:1
                                 userInfo:@{NSLocalizedDescriptionKey :
                                                [NSString stringWithFormat:@"%@ (%@)", probe,
                                                    [server diagnostics]]}];
    }
    return probe == nil;
}

- (nullable NSString *)waitForDownloadOfTarget:(VLVSimulatorTarget *)target
                                      progress:(nullable VLVDownloadProgressHandler)progress
{
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSString *path = nil;
    __block NSError *failure = nil;

    BOOL started = [[VLVDownloadManager shared] startDownloadForTarget:target
                                                              progress:progress
                                                            completion:^(NSString *payloadPath, NSError *error) {
        path = payloadPath;
        failure = error;
        dispatch_semaphore_signal(semaphore);
    }];
    if (!started) {
        return @"startDownloadForTarget: returned NO";
    }

    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(45 * NSEC_PER_SEC));
    if (dispatch_semaphore_wait(semaphore, deadline) != 0) {
        [[VLVDownloadManager shared] cancel];
        return @"timed out waiting for the download";
    }
    if (failure != nil) {
        return [NSString stringWithFormat:@"download failed: %@", failure.localizedDescription];
    }
    if (path.length == 0) {
        return @"download finished without a payload path";
    }
    return nil;
}

#pragma mark - Tests

- (NSString *)testPaths
{
    NSString *failure = STFailure([[NSFileManager defaultManager] fileExistsAtPath:VLVDataRoot()],
                                  @"data root was not created: %@", VLVDataRoot());
    if (failure) {
        return failure;
    }
    failure = STFailure([VLVFormatBytes(0) isEqualToString:@"0 bytes"],
                        @"VLVFormatBytes(0) = %@", VLVFormatBytes(0));
    if (failure) {
        return failure;
    }
    failure = STFailure([VLVFormatBytes(1024) isEqualToString:@"1 KB"],
                        @"VLVFormatBytes(1024) = %@", VLVFormatBytes(1024));
    return failure;
}

- (NSString *)testSHA256
{
    NSArray *vectors = @[
        @[ @"", @"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" ],
        @[ @"abc", @"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" ],
        @[ @"hello world", @"b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9" ],
    ];
    for (NSArray *vector in vectors) {
        NSString *hash = [VLVSHA256 hashOfData:[vector[0] dataUsingEncoding:NSUTF8StringEncoding]];
        NSString *failure = STFailure([hash isEqualToString:vector[1]],
                                      @"hash of '%@' = %@", vector[0], hash);
        if (failure) {
            return failure;
        }
    }

    // The streaming implementation must agree with the in-memory one on a
    // multi-megabyte payload, not just on the short known vectors above.
    NSString *streamPath = [STScratchDirectory(@"selftest-hash")
                            stringByAppendingPathComponent:@"stream.bin"];
    if (![STStreamFixture() writeToFile:streamPath options:NSDataWritingAtomic error:NULL]) {
        return @"could not write the stream fixture";
    }
    NSString *expected = STStreamSHA256();
    NSString *actual = [VLVSHA256 hashOfFileAtPath:streamPath];
    NSString *failure = STFailure([actual isEqualToString:expected],
                                  @"file hash %@ != %@", actual, expected);
    if (failure) {
        return failure;
    }
    unsigned long long size = VLVSizeOfItem(streamPath);
    VLVRemoveItem(streamPath, NULL);
    return STFailure(size == STStreamFixture().length, @"stream fixture is %llu bytes", size);
}

- (NSString *)testState
{
    VLVState *state = [VLVState shared];
    NSString *targetID = [STTargetPrefix stringByAppendingString:@"state"];
    NSString *payload = STScratchDirectory(@"selftest-state-payload");
    [[@"payload" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:
        [payload stringByAppendingPathComponent:@"file.bin"] atomically:YES];

    VLVImageRecord *image = [[VLVImageRecord alloc] init];
    image.targetID = targetID;
    image.payloadPath = payload;
    image.size = 7;
    image.sha256 = @"deadbeef";
    image.downloadedAt = [NSDate date].timeIntervalSince1970;
    [state setImageRecord:image];
    [state save];

    VLVImageRecord *reloaded = [state imageForTarget:targetID];
    NSString *failure = STFailure(reloaded != nil && [reloaded.payloadPath isEqualToString:payload],
                                  @"image record did not survive the store (got %@)", reloaded);
    if (failure) {
        return failure;
    }

    NSString *json = [NSString stringWithContentsOfFile:VLVStateFile()
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    failure = STFailure([json containsString:targetID], @"state file does not mention %@", targetID);
    if (failure) {
        return failure;
    }

    VLVSetupRecord *setup = [[VLVSetupRecord alloc] init];
    setup.targetID = targetID;
    setup.engineID = @"solarium";
    setup.profileID = @"iPhone10,2";
    setup.runtimePath = [payload stringByAppendingPathComponent:@"Test.simruntime"];
    setup.completedAt = [NSDate date].timeIntervalSince1970;
    [state setSetupRecord:setup];
    failure = STFailure(state.allSetups.count >= 1, @"setup record was not stored");
    if (failure) {
        return failure;
    }

    // Removed payloads must be dropped by reconcileWithDisk.
    VLVRemoveItem(payload, NULL);
    [state reconcileWithDisk];
    failure = STFailure([state imageForTarget:targetID] == nil,
                        @"reconcile kept a record whose payload is gone");
    if (failure) {
        return failure;
    }

    [state removeSetupsForTarget:targetID];
    [state removeImageForTarget:targetID];
    [state save];
    VLVRemoveItem(payload, NULL);
    return nil;
}

- (NSString *)testProcess
{
    int status = -1;
    NSString *output = nil;
    NSError *error = nil;
    BOOL launched = [VLVProcess runAndWait:@"/bin/echo"
                                 arguments:@[ @"velvet-selftest" ]
                                    status:&status
                                    output:&output
                                     error:&error];
    NSString *failure = STFailure(launched && status == 0, @"echo failed: %@", error.localizedDescription);
    if (failure) {
        return failure;
    }
    failure = STFailure([output containsString:@"velvet-selftest"], @"unexpected output: %@", output);
    if (failure) {
        return failure;
    }

    // Children must never inherit an empty PATH: helpers shell out, and a bare
    // `sleep`/`launchctl` would fail with "command not found".
    error = nil;
    launched = [VLVProcess runAndWait:@"/bin/sh"
                            arguments:@[ @"-c", @"printf '%s' \"$PATH\"" ]
                               status:&status
                               output:&output
                                error:&error];
    failure = STFailure(launched && status == 0 && output.length > 0,
                        @"children get no PATH (status %d, output %@)",
                        status, output ?: @"(none)");
    if (failure) {
        return failure;
    }

    error = nil;
    launched = [VLVProcess runAndWait:@"/usr/bin/velvet-does-not-exist"
                            arguments:@[]
                               status:&status
                               output:&output
                                error:&error];
    return STFailure(!launched && error != nil, @"a missing binary must report an error");
}

- (NSString *)testZipExtraction
{
    NSString *archive = STResourcePath(@"sample", @"zip");
    if (archive.length == 0) {
        return @"sample.zip is missing from the bundle";
    }
    NSString *destination = STScratchDirectory(@"selftest-zip");
    NSError *error = nil;
    if (![VLVZip extractArchiveAtPath:archive toDirectory:destination error:&error]) {
        return [NSString stringWithFormat:@"extract failed: %@", error.localizedDescription];
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [destination stringByAppendingPathComponent:
                      @"Sample.simruntime/Contents/Resources/RuntimeRoot"];

    NSString *plist = [root stringByAppendingPathComponent:@"../../Info.plist"];
    plist = [plist stringByStandardizingPath];
    NSString *failure = STFailure([fm fileExistsAtPath:plist], @"Contents/Info.plist was not extracted");
    if (failure) {
        return failure;
    }

    NSString *blob = [root stringByAppendingPathComponent:@"System/Library/blob.bin"];
    NSString *blobHash = [VLVSHA256 hashOfFileAtPath:blob];
    failure = STFailure([blobHash isEqualToString:STFixtures()[@"blobSHA256"]],
                        @"blob.bin hash %@ != %@", blobHash, STFixtures()[@"blobSHA256"]);
    if (failure) {
        return failure;
    }

    NSString *library = [root stringByAppendingPathComponent:@"usr/lib/libtest.dylib"];
    NSDictionary *attributes = [fm attributesOfItemAtPath:library error:NULL];
    unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
    failure = STFailure(size == [STFixtures()[@"librarySize"] unsignedLongLongValue],
                        @"stored entry has %llu bytes", size);
    if (failure) {
        return failure;
    }
    NSNumber *permissions = attributes[NSFilePosixPermissions];
    failure = STFailure((permissions.unsignedShortValue & 0111) != 0,
                        @"executable bit was lost (mode %o)", permissions.unsignedShortValue);
    if (failure) {
        return failure;
    }

    NSString *link = [root stringByAppendingPathComponent:@"usr/lib/link.dylib"];
    NSString *linkTarget = [fm destinationOfSymbolicLinkAtPath:link error:NULL];
    failure = STFailure([linkTarget isEqualToString:@"libtest.dylib"],
                        @"symlink target is %@", linkTarget ?: @"(none)");
    if (failure) {
        return failure;
    }

    NSString *unicodePath = [root stringByAppendingPathComponent:@"System/Library/café.txt"];
    return STFailure([fm fileExistsAtPath:unicodePath], @"non-ASCII entry name was not preserved");
}

- (NSString *)testZipTraversal
{
    NSString *archive = STResourcePath(@"evil", @"zip");
    if (archive.length == 0) {
        return @"evil.zip is missing from the bundle";
    }
    NSString *parent = STScratchDirectory(@"selftest-zip-traversal");
    NSString *destination = [parent stringByAppendingPathComponent:@"out"];
    VLVEnsureDirectory(destination, NULL);

    NSError *error = nil;
    BOOL extracted = [VLVZip extractArchiveAtPath:archive toDirectory:destination error:&error];
    NSString *escaped = [parent stringByAppendingPathComponent:@"escaped.txt"];

    NSString *failure = STFailure(!extracted, @"a traversal archive must fail to extract");
    if (failure) {
        return failure;
    }
    failure = STFailure(error != nil, @"no error was reported for the traversal archive");
    if (failure) {
        return failure;
    }
    failure = STFailure(![[NSFileManager defaultManager] fileExistsAtPath:escaped],
                        @"traversal wrote %@", escaped);
    VLVRemoveItem(parent, NULL);
    return failure;
}

- (NSString *)testDownload
{
    NSError *error = nil;
    if (![self startServerServingResources:&error]) {
        return [NSString stringWithFormat:@"server: %@", error.localizedDescription];
    }
    self.server.chunkDelay = 0;

    NSString *identifier = [STTargetPrefix stringByAppendingString:@"download"];
    [self clearArtifactsForTargetID:identifier];
    NSString *url = [[self.server.baseURLString stringByAppendingString:@"/stream.bin"] copy];
    VLVSimulatorTarget *target = [self targetWithID:identifier
                                               name:@"Self-test stream"
                                             source:url
                                           checksum:STStreamSHA256()
                                               size:(long long)STStreamFixture().length];

    __block NSInteger progressCalls = 0;
    __block double lastFraction = -1;
    __block BOOL monotonic = YES;
    __block BOOL reachedEnd = NO;

    NSString *failure = [self waitForDownloadOfTarget:target progress:^(double fraction, long long received, long long expected) {
        progressCalls++;
        if (fraction + 0.000001 < lastFraction) {
            monotonic = NO;
        }
        lastFraction = fraction;
        if (fraction >= 0.999) {
            reachedEnd = YES;
        }
        (void)received;
        (void)expected;
    }];
    if (failure) {
        return failure;
    }

    NSString *payload = [[VLVDownloadManager shared] existingPayloadPathForTarget:target];
    failure = STFailure(payload != nil, @"payload path is missing after the download");
    if (failure) {
        return failure;
    }
    unsigned long long size = VLVSizeOfItem(payload);
    failure = STFailure(size == STStreamFixture().length,
                        @"downloaded %llu bytes", size);
    if (failure) {
        return failure;
    }
    failure = STFailure(progressCalls > 1 && monotonic && reachedEnd,
                        @"progress calls=%ld monotonic=%d reachedEnd=%d",
                        (long)progressCalls, monotonic, reachedEnd);
    if (failure) {
        return failure;
    }

    VLVRemoveItem(payload, NULL);
    return nil;
}

- (NSString *)testDownloadChecksum
{
    if (![self startServerServingResources:NULL]) {
        return @"loopback server did not start";
    }
    self.server.chunkDelay = 0;

    NSString *identifier = [STTargetPrefix stringByAppendingString:@"checksum"];
    [self clearArtifactsForTargetID:identifier];
    NSString *url = [[self.server.baseURLString stringByAppendingString:@"/stream.bin"] copy];
    VLVSimulatorTarget *target = [self targetWithID:identifier
                                               name:@"Self-test checksum"
                                             source:url
                                           checksum:@"0000000000000000000000000000000000000000000000000000000000000000"
                                               size:(long long)STStreamFixture().length];

    NSString *failure = [self waitForDownloadOfTarget:target progress:nil];
    if (failure == nil) {
        return @"a wrong checksum was accepted";
    }
    if (![failure containsString:@"Checksum mismatch"]) {
        return [NSString stringWithFormat:@"the download failed for the wrong reason: %@", failure];
    }
    [[VLVDownloadManager shared] cancel];

    NSString *payload = [[VLVDownloadManager shared] existingPayloadPathForTarget:target];
    if (payload.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:payload]) {
        VLVRemoveItem(payload, NULL);
        return @"the rejected payload was kept on disk";
    }
    return nil;
}

- (NSString *)testDownloadResume
{
    NSError *serverError = nil;
    if (![self startServerServingResources:&serverError]) {
        return [NSString stringWithFormat:@"loopback server did not start: %@",
                                          serverError.localizedDescription ?: @"unknown"];
    }
    // ~64 KiB per 30 ms: an 8 MiB transfer lasts several seconds, so a timer
    // can cancel it reliably in the middle.
    self.server.chunkDelay = 0.03;

    NSString *identifier = [STTargetPrefix stringByAppendingString:@"resume"];
    [self clearArtifactsForTargetID:identifier];
    NSString *url = [[self.server.baseURLString stringByAppendingString:@"/stream.bin"] copy];
    VLVSimulatorTarget *target = [self targetWithID:identifier
                                               name:@"Self-test resume"
                                             source:url
                                           checksum:STStreamSHA256()
                                               size:(long long)STStreamFixture().length];

    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block BOOL cancelled = NO;
    __block BOOL reachedHalfway = NO;
    __block NSError *firstError = nil;
    __block NSString *firstPath = nil;

    [[VLVDownloadManager shared] startDownloadForTarget:target
        progress:^(double fraction, long long received, long long expected) {
            if (fraction >= 0.05) {
                reachedHalfway = YES;
            }
            (void)received;
            (void)expected;
        }
        completion:^(NSString *path, NSError *error) {
            firstPath = path;
            firstError = error;
            dispatch_semaphore_signal(semaphore);
        }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        cancelled = YES;
        [[VLVDownloadManager shared] cancel];
    });

    if (dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC))) != 0) {
        self.server.chunkDelay = 0;
        [[VLVDownloadManager shared] cancel];
        return @"the first download never reported the cancellation";
    }
    self.server.chunkDelay = 0;

    if (!cancelled) {
        return [NSString stringWithFormat:@"the download finished before it could be cancelled (%@, %@; url=%@; %@)",
                                          firstError.localizedDescription ?: @"no error",
                                          firstPath.lastPathComponent ?: @"no payload",
                                          url, [self.server diagnostics]];
    }
    if (!reachedHalfway) {
        return @"the transfer made no progress before it was cancelled";
    }
    if (!(firstError.domain == NSURLErrorDomain && firstError.code == NSURLErrorCancelled)) {
        return [NSString stringWithFormat:@"the cancelled transfer reported %@ (%@ %ld)",
                                          firstError.localizedDescription ?: @"no error",
                                          firstError.domain ?: @"-", (long)firstError.code];
    }

    NSString *resumeFile = [VLVImagesDirectory() stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"%@.resume", identifier]];
    NSString *failure = STFailure([[NSFileManager defaultManager] fileExistsAtPath:resumeFile],
                                  @"no resume data was written");
    if (failure) {
        return failure;
    }

    NSUInteger rangesBefore = self.server.rangeRequestCount;
    failure = [self waitForDownloadOfTarget:target progress:nil];
    if (failure) {
        return failure;
    }

    failure = STFailure(self.server.rangeRequestCount > rangesBefore,
                        @"the resumed transfer did not send a Range request");
    if (failure) {
        return failure;
    }

    NSString *payload = [[VLVDownloadManager shared] existingPayloadPathForTarget:target];
    NSString *hash = payload ? [VLVSHA256 hashOfFileAtPath:payload] : nil;
    failure = STFailure([hash isEqualToString:STStreamSHA256()],
                        @"resumed payload hash %@", hash ?: @"(missing)");
    VLVRemoveItem(payload, NULL);
    VLVRemoveItem(resumeFile, NULL);
    return failure;
}


- (NSString *)testResumeDataGuard
{
    NSError *serverError = nil;
    if (![self startServerServingResources:&serverError]) {
        return [NSString stringWithFormat:@"loopback server did not start: %@",
                                          serverError.localizedDescription ?: @"unknown"];
    }

    NSString *identifier = [STTargetPrefix stringByAppendingString:@"resumeguard"];
    [self clearArtifactsForTargetID:identifier];
    NSString *url = [[self.server.baseURLString stringByAppendingString:@"/stream.bin"] copy];
    VLVSimulatorTarget *target = [self targetWithID:identifier
                                               name:@"Self-test resume guard"
                                             source:url
                                           checksum:STStreamSHA256()
                                               size:(long long)STStreamFixture().length];

    // A resume blob whose partial file is gone must never reach NSURLSession:
    // CFNetwork aborts the process when the referenced file is missing.
    NSString *resumePath = [VLVImagesDirectory() stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"%@.resume", identifier]];
    NSString *metadataPath = [resumePath stringByAppendingString:@".source"];
    NSString *missing = [VLVImagesDirectory() stringByAppendingPathComponent:@"gone-partial.tmp"];
    NSDictionary *stale = @{
        @"NSURLSessionDownloadURL" : url,
        @"NSURLSessionResumeInfoLocalPath" : missing,
        @"NSURLSessionResumeByteRange" : @"0-1048575",
    };
    // Shape it like the real thing: current iOS resume data is a keyed archive,
    // not a flat plist.
    NSData *blob = [NSKeyedArchiver archivedDataWithRootObject:stale
                                        requiringSecureCoding:NO
                                                        error:NULL];
    if (blob.length == 0 || ![blob writeToFile:resumePath atomically:YES]) {
        return @"could not write the stale resume blob";
    }
    [url writeToFile:metadataPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    NSString *failure = [self waitForDownloadOfTarget:target progress:nil];
    if (failure) {
        return failure;
    }
    NSString *payload = [[VLVDownloadManager shared] existingPayloadPathForTarget:target];
    NSString *hash = payload ? [VLVSHA256 hashOfFileAtPath:payload] : nil;
    VLVRemoveItem(payload, NULL);
    if (![hash isEqualToString:STStreamSHA256()]) {
        return [NSString stringWithFormat:@"the fresh download was corrupted (%@)",
                                          hash ?: @"(missing)"];
    }
    failure = STFailure(![[NSFileManager defaultManager] fileExistsAtPath:resumePath],
                        @"the unusable resume blob was kept");
    VLVRemoveItem(resumePath, NULL);
    VLVRemoveItem(metadataPath, NULL);
    return failure;
}

- (NSString *)testEngineDirectory
{
    VLVEngine *engine = [VLVEngine engineWithIdentifier:@"solarium"];
    VLVSimulatorTarget *target = [self targetWithID:@"ios26" name:@"iOS 26" source:nil checksum:nil size:0];
    VLVDeviceProfile *profile = [self profileWithID:@"iPhone10,2" name:@"iPhone 8 Plus"];

    NSString *payloadRoot = STScratchDirectory(@"selftest-engine-dir");
    NSString *runtime = [payloadRoot stringByAppendingPathComponent:@"Test.simruntime"];
    VLVEnsureDirectory([runtime stringByAppendingPathComponent:@"Contents/Resources/RuntimeRoot"], NULL);
    [@"mode" writeToFile:[runtime stringByAppendingPathComponent:@"Contents/Resources/RuntimeRoot/marker"]
              atomically:YES
                encoding:NSUTF8StringEncoding
                   error:NULL];
    NSDictionary *plist = @{@"CFBundlePackageType" : @"SIFR", @"CFBundleName" : @"Test"};
    NSString *failure = STFailure([plist writeToFile:
                                   [runtime stringByAppendingPathComponent:@"Contents/Info.plist"]
                                            atomically:YES],
                                  @"could not write the dummy runtime plist");
    if (failure) {
        return failure;
    }

    NSString *destination = [VLVRuntimesDirectory() stringByAppendingPathComponent:@"selftest-dir"];
    VLVRemoveItem(destination, NULL);
    NSError *error = nil;
    NSString *prepared = nil;
    BOOL ok = [engine preparePayloadAtPath:runtime
                                    target:target
                                   profile:profile
                               destination:destination
                               runtimePath:&prepared
                                     error:&error];
    if (!ok) {
        return [NSString stringWithFormat:@"prepare failed: %@", error.localizedDescription];
    }

    failure = STFailure([prepared.lastPathComponent isEqualToString:@"Test.simruntime"],
                        @"runtime bundle is %@", prepared.lastPathComponent);
    if (failure) {
        return failure;
    }

    NSString *overlay = [prepared stringByAppendingPathComponent:
                         @"Contents/Resources/VelvetOverlay/engine.json"];
    NSDictionary *info = [NSJSONSerialization JSONObjectWithData:
                          [NSData dataWithContentsOfFile:overlay] options:0 error:NULL];
    failure = STFailure([info[@"engine"] isEqualToString:@"solarium"] &&
                        [info[@"mode"] isEqualToString:@"stable"] &&
                        [info[@"profile"] isEqualToString:@"iPhone10,2"],
                        @"overlay contents: %@", info);
    if (failure) {
        return failure;
    }

    NSString *marker = [destination stringByAppendingPathComponent:@"VelvetSetup.json"];
    failure = STFailure([[NSFileManager defaultManager] fileExistsAtPath:marker],
                        @"VelvetSetup.json is missing");
    VLVRemoveItem(destination, NULL);
    VLVRemoveItem(payloadRoot, NULL);
    return failure;
}

- (NSString *)testEngineZip
{
    NSString *archive = STResourcePath(@"sample", @"zip");
    if (archive.length == 0) {
        return @"sample.zip is missing from the bundle";
    }
    VLVEngine *engine = [VLVEngine engineWithIdentifier:@"legacy"];
    VLVSimulatorTarget *target = [self targetWithID:@"ios26" name:@"iOS 26" source:nil checksum:nil size:0];
    VLVDeviceProfile *profile = [self profileWithID:@"iPhone10,2" name:@"iPhone 8 Plus"];

    NSString *destination = [VLVRuntimesDirectory() stringByAppendingPathComponent:@"selftest-zip"];
    VLVRemoveItem(destination, NULL);
    NSError *error = nil;
    NSString *prepared = nil;
    if (![engine preparePayloadAtPath:archive
                               target:target
                              profile:profile
                          destination:destination
                          runtimePath:&prepared
                                error:&error]) {
        return [NSString stringWithFormat:@"prepare failed: %@", error.localizedDescription];
    }

    NSString *failure = STFailure([prepared.lastPathComponent isEqualToString:@"Sample.simruntime"],
                                  @"runtime bundle is %@", prepared.lastPathComponent);
    if (failure) {
        return failure;
    }

    NSString *blob = [prepared stringByAppendingPathComponent:
                      @"Contents/Resources/RuntimeRoot/System/Library/blob.bin"];
    NSString *hash = [VLVSHA256 hashOfFileAtPath:blob];
    failure = STFailure([hash isEqualToString:STFixtures()[@"blobSHA256"]],
                        @"extracted blob hash %@", hash);
    VLVRemoveItem(destination, NULL);
    return failure;
}

- (NSString *)testEngineRejectsDMG
{
    VLVEngine *engine = [VLVEngine engineWithIdentifier:@"solarium"];
    VLVSimulatorTarget *target = [self targetWithID:@"ios26" name:@"iOS 26" source:nil checksum:nil size:0];
    VLVDeviceProfile *profile = [self profileWithID:@"iPhone10,2" name:@"iPhone 8 Plus"];

    NSString *scratch = STScratchDirectory(@"selftest-dmg");
    NSString *dmg = [scratch stringByAppendingPathComponent:@"runtime.dmg"];
    [[NSData dataWithBytes:"\x00\x01\x02" length:3] writeToFile:dmg atomically:YES];

    NSString *destination = [VLVRuntimesDirectory() stringByAppendingPathComponent:@"selftest-dmg"];
    VLVRemoveItem(destination, NULL);
    NSError *error = nil;
    NSString *prepared = nil;
    BOOL ok = [engine preparePayloadAtPath:dmg
                                    target:target
                                   profile:profile
                               destination:destination
                               runtimePath:&prepared
                                     error:&error];
    NSString *failure = STFailure(!ok && error != nil, @"a .dmg payload must be rejected");
    if (failure) {
        VLVRemoveItem(scratch, NULL);
        return failure;
    }
    failure = STFailure([error.localizedDescription containsString:@"simruntime"] ||
                        [error.localizedDescription containsString:@"Unsupported"],
                        @"unhelpful error: %@", error.localizedDescription);
    VLVRemoveItem(scratch, NULL);
    VLVRemoveItem(destination, NULL);
    return failure;
}

- (NSString *)testEngineGating
{
    VLVEngine *sol = [VLVEngine engineWithIdentifier:@"sol"];
    VLVEngine *solarium = [VLVEngine engineWithIdentifier:@"solarium"];
    VLVSimulatorTarget *ios27 = [self targetWithID:@"ios27" name:@"iOS 27" source:nil checksum:nil size:0];
    VLVSimulatorTarget *ios26 = [self targetWithID:@"ios26" name:@"iOS 26" source:nil checksum:nil size:0];

    NSString *failure = STFailure([sol supportsTarget:ios27] && [sol supportsTarget:ios26] &&
                                  ![solarium supportsTarget:ios27] && [solarium supportsTarget:ios26],
                                  @"gating: sol27=%d sol26=%d solarium27=%d solarium26=%d",
                                  [sol supportsTarget:ios27], [sol supportsTarget:ios26],
                                  [solarium supportsTarget:ios27], [solarium supportsTarget:ios26]);
    if (failure) {
        return failure;
    }
    failure = STFailure([VLVEngine allEngines].count == 3, @"expected 3 engines");
    if (failure) {
        return failure;
    }
    failure = STFailure(sol.isExperimental && !solarium.isExperimental,
                        @"engine experimental flags are wrong");
    return failure;
}


#pragma mark - Synthetic runtime fixtures

/// Builds a `.simruntime` that looks like what Xcode installs: Info.plist,
/// RuntimeRoot/sbin/launchd_sim, usr/lib/dyld_sim, a shared cache and
/// SpringBoard.app. Nothing here is a real runtime; the checks only read the
/// bundle layout.
static NSString *STWriteInfoPlist(NSString *runtime, NSDictionary *info)
{
    NSString *contents = [runtime stringByAppendingPathComponent:@"Contents"];
    VLVEnsureDirectory(contents, NULL);
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:info
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:NULL];
    [data writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
    return [contents stringByAppendingPathComponent:@"Resources/RuntimeRoot"];
}

static BOOL STWriteExecutable(NSString *path, NSString *body)
{
    if (![body writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        return NO;
    }
    chmod(path.fileSystemRepresentation, 0755);
    return YES;
}

static NSString *STCreateRuntimeFixture(NSString *name)
{
    NSString *root = [[STScratchDirectory(@"selftest-runtime") stringByAppendingPathComponent:name]
                      copy];
    VLVRemoveItem(root, NULL);
    NSString *runtimeRoot = STWriteInfoPlist(root, @{
        @"CFBundleIdentifier" : @"com.apple.CoreSimulator.SimRuntime.iOS-26-0",
        @"CFBundleName" : name,
        @"CFBundleVersion" : @"26.0",
        @"CFBundlePackageType" : @"SIFR",
        @"DTPlatformName" : @"iphonesimulator",
    });

    VLVEnsureDirectory([runtimeRoot stringByAppendingPathComponent:@"sbin"], NULL);
    STWriteExecutable([runtimeRoot stringByAppendingPathComponent:@"sbin/launchd_sim"],
                      @"#!/bin/sh\nexit 0\n");
    VLVEnsureDirectory([runtimeRoot stringByAppendingPathComponent:@"usr/lib"], NULL);
    STWriteExecutable([runtimeRoot stringByAppendingPathComponent:@"usr/lib/dyld_sim"], @"");
    NSString *cacheDir =
        [runtimeRoot stringByAppendingPathComponent:@"System/Library/Caches/com.apple.dyld"];
    VLVEnsureDirectory(cacheDir, NULL);
    STWriteExecutable([cacheDir stringByAppendingPathComponent:@"dyld_shared_cache_arm64e"], @"cache");
    VLVEnsureDirectory([runtimeRoot
                           stringByAppendingPathComponent:@"System/Library/CoreServices/SpringBoard.app"],
                       NULL);
    return root;
}

- (NSString *)testRuntimeInspection
{
    NSString *runtime = STCreateRuntimeFixture(@"iOS 26.simruntime");
    VLVRuntimeInspection *inspection = [VLVRuntimeInspection inspectRuntimeAtPath:runtime];
    if (!inspection.isBootable) {
        return [NSString stringWithFormat:@"a complete runtime was rejected: %@",
                                          inspection.failureSummary];
    }
    NSString *failure = STFailure([inspection.runtimeRoot hasSuffix:@"Contents/Resources/RuntimeRoot"],
                                  @"unexpected runtime root: %@", inspection.runtimeRoot);
    if (failure) {
        return failure;
    }
    failure = STFailure([inspection.bundleIdentifier
                            isEqualToString:@"com.apple.CoreSimulator.SimRuntime.iOS-26-0"],
                        @"unexpected bundle id: %@", inspection.bundleIdentifier);
    if (failure) {
        return failure;
    }

    // A runtime without launchd_sim cannot boot and must say so.
    VLVRemoveItem([inspection.runtimeRoot stringByAppendingPathComponent:@"sbin/launchd_sim"], NULL);
    inspection = [VLVRuntimeInspection inspectRuntimeAtPath:runtime];
    if (inspection.isBootable) {
        return @"a runtime without launchd_sim was accepted";
    }
    failure = STFailure([inspection.failureSummary containsString:@"launchd_sim"],
                        @"the failure did not name launchd_sim: %@", inspection.failureSummary);
    if (failure) {
        return failure;
    }

    // A device runtime (DTPlatformName = iphoneos) must be rejected.
    NSString *deviceRuntime = STCreateRuntimeFixture(@"iOS 26 device.simruntime");
    STWriteInfoPlist(deviceRuntime, @{
        @"CFBundleIdentifier" : @"com.apple.CoreSimulator.SimRuntime.iOS-26-0",
        @"CFBundleVersion" : @"26.0",
        @"DTPlatformName" : @"iphoneos",
    });
    inspection = [VLVRuntimeInspection inspectRuntimeAtPath:deviceRuntime];
    if (inspection.isBootable) {
        return @"a device (iphoneos) runtime was accepted";
    }
    failure = STFailure([inspection.failureSummary containsString:@"platform"] ||
                            [inspection.failureSummary containsString:@"Target platform"],
                        @"the failure did not explain the platform: %@", inspection.failureSummary);
    if (failure) {
        return failure;
    }

    // Not a bundle at all.
    NSString *missing = [STScratchDirectory(@"selftest-runtime")
                         stringByAppendingPathComponent:@"not-a-runtime.simruntime"];
    inspection = [VLVRuntimeInspection inspectRuntimeAtPath:missing];
    return STFailure(!inspection.isBootable, @"a missing runtime was accepted");
}

- (NSString *)testDeviceHome
{
    NSString *root = STScratchDirectory(@"selftest-device-home");
    VLVRemoveItem(root, NULL);
    VLVSimulatorHome *home = [VLVSimulatorHome homeInDirectory:root
                                                    deviceName:@"iPhone 8 Plus"
                                                 targetVersion:@"26.0"];
    NSString *runtimeRoot = @"/runtime/root";
    NSError *error = nil;
    if (![home prepareWithRuntimeRoot:runtimeRoot modelIdentifier:@"iPhone10,2" error:&error]) {
        return [NSString stringWithFormat:@"preparation failed: %@", error.localizedDescription];
    }

    NSArray<NSString *> *directories = @[
        @"data/Containers/Data/Application",
        @"data/Library/Preferences",
        @"data/Media",
        @"data/tmp",
        @"data/var/run",
    ];
    for (NSString *relative in directories) {
        NSString *path = [root stringByAppendingPathComponent:relative];
        BOOL isDirectory = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory] ||
            !isDirectory) {
            return [NSString stringWithFormat:@"missing device directory: %@", relative];
        }
    }

    NSData *data = [NSData dataWithContentsOfFile:home.bootstrapPath];
    if (data == nil) {
        return @"no launchd bootstrap plist was written";
    }
    NSDictionary *job = [NSPropertyListSerialization propertyListWithData:data
                                                                  options:NSPropertyListImmutable
                                                                   format:NULL
                                                                    error:NULL];
    if (![job isKindOfClass:[NSDictionary class]]) {
        return @"the bootstrap plist did not parse";
    }
    NSString *failure = STFailure([job[@"Label"] containsString:home.udid],
                                  @"unexpected label: %@", job[@"Label"]);
    if (failure) {
        return failure;
    }
    failure = STFailure([job[@"ProgramArguments"] count] >= 2,
                        @"ProgramArguments: %@", job[@"ProgramArguments"]);
    if (failure) {
        return failure;
    }
    NSDictionary *environment = job[@"EnvironmentVariables"];
    failure = STFailure([environment[@"SIMULATOR_ROOT"] isEqualToString:runtimeRoot],
                        @"SIMULATOR_ROOT: %@", environment[@"SIMULATOR_ROOT"]);
    if (failure) {
        return failure;
    }
    failure = STFailure([environment[@"SIMULATOR_MODEL_IDENTIFIER"] isEqualToString:@"iPhone10,2"],
                        @"SIMULATOR_MODEL_IDENTIFIER: %@", environment[@"SIMULATOR_MODEL_IDENTIFIER"]);
    if (failure) {
        return failure;
    }
    failure = STFailure([environment[@"SIMULATOR_DATA_DIRECTORY"] isEqualToString:home.dataPath],
                        @"SIMULATOR_DATA_DIRECTORY: %@", environment[@"SIMULATOR_DATA_DIRECTORY"]);
    if (failure) {
        return failure;
    }
    failure = STFailure([environment[@"SIMULATOR_UDID"] isEqualToString:home.udid],
                        @"SIMULATOR_UDID: %@", environment[@"SIMULATOR_UDID"]);
    if (failure) {
        return failure;
    }

    // The same setup must always boot as the same device.
    VLVSimulatorHome *again = [VLVSimulatorHome homeInDirectory:root
                                                     deviceName:@"iPhone 8 Plus"
                                                  targetVersion:@"26.0"];
    failure = STFailure([again.udid isEqualToString:home.udid], @"the device UDID changed between boots");
    if (failure) {
        return failure;
    }
    VLVSimulatorHome *other = [VLVSimulatorHome homeInDirectory:[root stringByAppendingString:@"-other"]
                                                     deviceName:@"iPhone 8 Plus"
                                                  targetVersion:@"26.0"];
    return STFailure(![other.udid isEqualToString:home.udid],
                     @"two different setups share a device UDID");
}


- (NSString *)testSpawnMatrix
{
    NSString *helpers = STScratchDirectory(@"matrix-helpers");
    NSString *script = [helpers stringByAppendingPathComponent:@"slow-helper"];
    if (!STWriteExecutable(script,
                           @"#!/bin/sh\n"
                            "echo 'matrix: hello'\n"
                            "/bin/sleep 20\n")) {
        return @"could not write the helper";
    }

    void (^wait)(NSString *, VLVProcess *, NSTimeInterval) = ^(NSString *label, VLVProcess *process, NSTimeInterval seconds) {
        VLVLog(@"[matrix] %@ launched pid %d", label, process.pid);
        [NSThread sleepForTimeInterval:seconds];
        VLVLog(@"[matrix] %@ survived %.0fs (running=%d)", label, seconds, process.isRunning);
        [process terminate];
    };

    VLVLog(@"[matrix] step 1: /bin/sh -c with a line handler");
    VLVProcess *one = [VLVProcess launch:@"/bin/sh"
                                arguments:@[ @"-c", @"echo matrix-one; sleep 20" ]
                              environment:nil
                              lineHandler:^(NSString *line) { VLVLog(@"[matrix] 1: %@", line); }
                               completion:^(int status, NSString *output) {
                                   VLVLog(@"[matrix] 1 exited %d", status);
                               }];
    wait(@"step 1", one, 4);

    VLVLog(@"[matrix] step 2: tmp script, no environment overrides");
    VLVProcess *two = [VLVProcess launch:script
                                arguments:@[]
                              environment:nil
                              lineHandler:^(NSString *line) { VLVLog(@"[matrix] 2: %@", line); }
                               completion:^(int status, NSString *output) {
                                   VLVLog(@"[matrix] 2 exited %d", status);
                               }];
    wait(@"step 2", two, 4);

    VLVLog(@"[matrix] step 3: tmp script with the device environment");
    VLVProcess *three = [VLVProcess launch:script
                                arguments:@[ @"--runtime", @"/tmp/x" ]
                              environment:@{ @"SIMULATOR_UDID" : @"ABCD-1234",
                                             @"SIMULATOR_MODEL_IDENTIFIER" : @"iPhone10,2",
                                             @"SIMULATOR_ROOT" : @"/tmp/root",
                                             @"SIMULATOR_DATA_DIRECTORY" : @"/tmp/data" }
                              lineHandler:^(NSString *line) { VLVLog(@"[matrix] 3: %@", line); }
                               completion:^(int status, NSString *output) {
                                   VLVLog(@"[matrix] 3 exited %d", status);
                               }];
    wait(@"step 3", three, 4);

    VLVLog(@"[matrix] all steps survived");
    return nil;
}

- (NSString *)testBootChain
{
    NSString *runtime = STCreateRuntimeFixture(@"iOS 26.simruntime");
    NSString *setup = STScratchDirectory(@"selftest-chain");
    VLVRemoveItem(setup, NULL);
    NSString *helpers = STScratchDirectory(@"selftest-helpers");

    VLVBootChain *chain = [VLVBootChain chainWithRuntimePath:runtime
                                             setupDirectory:setup
                                                   targetID:@"ios26"
                                                 targetName:@"iOS 26"
                                              targetVersion:@"26.0"
                                                  profileID:@"iPhone10,2"
                                                   engineID:@"solarium"
                                            engineArguments:@[ @"--mode", @"stable" ]];
    chain.readinessTimeout = 10;

    NSString *ready = [helpers stringByAppendingPathComponent:@"ready-helper"];
    if (!STWriteExecutable(ready,
                           @"#!/bin/sh\n"
                            "echo 'sim26booter 2.0'\n"
                            "echo 'launchd_sim: started'\n"
                            "echo 'VELVET_BOOT_READY 4242'\n"
                            "/bin/sleep 10\n")) {
        return @"could not write the ready helper";
    }

    VLVBootReport *report = [chain runWithHelperPath:ready];
    if (!report.success) {
        return [NSString stringWithFormat:@"the ready helper did not boot: %@",
                                          report.error.localizedDescription ?: @"no error"];
    }
    NSString *output = [report.outputLines componentsJoinedByString:@"\n"];
    NSString *failure = STFailure([output containsString:@"VELVET_BOOT_READY"],
                                  @"readiness line missing from %@", output);
    if (failure) {
        [chain stop];
        return failure;
    }
    failure = STFailure([report.commandLine containsString:@"--data"],
                        @"the command line has no device data argument: %@", report.commandLine);
    if (failure) {
        [chain stop];
        return failure;
    }
    failure = STFailure([[NSFileManager defaultManager] fileExistsAtPath:report.home.bootstrapPath],
                        @"no bootstrap plist at %@", report.home.bootstrapPath);
    if (failure) {
        [chain stop];
        return failure;
    }
    failure = STFailure(chain.running, @"the helper should still be supervising");
    [chain stop];
    if (failure) {
        return failure;
    }

    // A helper that dies must surface its status and last words.
    NSString *bad = [helpers stringByAppendingPathComponent:@"failing-helper"];
    STWriteExecutable(bad,
                      @"#!/bin/sh\n"
                       "echo 'launchd_sim: dyld_sim is missing' >&2\n"
                       "exit 3\n");
    VLVBootChain *failing = [VLVBootChain chainWithRuntimePath:runtime
                                               setupDirectory:setup
                                                     targetID:@"ios26"
                                                   targetName:@"iOS 26"
                                                targetVersion:@"26.0"
                                                    profileID:@"iPhone10,2"
                                                     engineID:@"solarium"
                                              engineArguments:@[]];
    failing.readinessTimeout = 5;
    report = [failing runWithHelperPath:bad];
    if (report.success) {
        return @"a helper that exited 3 was reported as a successful boot";
    }
    failure = STFailure([report.error.localizedDescription containsString:@"3"],
                        @"the failure did not mention the exit status: %@",
                        report.error.localizedDescription);
    if (failure) {
        return failure;
    }
    output = [report.outputLines componentsJoinedByString:@"\n"];
    failure = STFailure([output containsString:@"dyld_sim is missing"],
                        @"the helper output was dropped: %@", output);
    if (failure) {
        return failure;
    }

    // A helper that never reports readiness must time out and be stopped.
    NSString *hanging = [helpers stringByAppendingPathComponent:@"hanging-helper"];
    STWriteExecutable(hanging, @"#!/bin/sh\n/bin/sleep 30\n");
    VLVBootChain *hangingChain = [VLVBootChain chainWithRuntimePath:runtime
                                                    setupDirectory:setup
                                                          targetID:@"ios26"
                                                        targetName:@"iOS 26"
                                                     targetVersion:@"26.0"
                                                         profileID:@"iPhone10,2"
                                                          engineID:@"solarium"
                                                   engineArguments:@[]];
    hangingChain.readinessTimeout = 0.5;
    report = [hangingChain runWithHelperPath:hanging];
    if (report.success) {
        return @"a helper that never reported readiness was accepted";
    }
    failure = STFailure([report.error.localizedDescription containsString:@"did not report running"],
                        @"unhelpful timeout error: %@", report.error.localizedDescription);
    if (failure) {
        return failure;
    }
    for (NSUInteger attempt = 0; attempt < 60 && hangingChain.running; attempt++) {
        usleep(50 * 1000);
    }
    failure = STFailure(!hangingChain.running, @"the timed-out helper was left running");
    if (failure) {
        return failure;
    }
    // The leader and every process in its group must be gone, not just hidden
    // behind the chain's state: a surviving `sleep` would keep the pipe open.
    pid_t helperPid = hangingChain.processIdentifier;
    for (NSUInteger attempt = 0; attempt < 60; attempt++) {
        if (kill(helperPid, 0) != 0 && kill(-helperPid, 0) != 0) {
            return nil;
        }
        usleep(50 * 1000);
    }
    return [NSString stringWithFormat:@"helper pid %d (or its group) survived the stop", helperPid];
}

- (NSString *)testBootContract
{
    VLVEngine *sol = [VLVEngine engineWithIdentifier:@"sol"];
    VLVSimulatorTarget *target = [self targetWithID:@"ios26" name:@"iOS 26" source:nil checksum:nil size:0];
    VLVDeviceProfile *profile = [self profileWithID:@"iPhone10,2" name:@"iPhone 8 Plus"];
    VLVSetupRecord *setup = [[VLVSetupRecord alloc] init];
    setup.targetID = target.identifier;
    setup.engineID = sol.identifier;
    setup.profileID = profile.identifier;
    setup.runtimePath = [VLVRuntimesDirectory() stringByAppendingPathComponent:@"selftest-boot/Runtime.simruntime"];
    setup.completedAt = [NSDate date].timeIntervalSince1970;
    VLVEnsureDirectory(setup.runtimePath, NULL);

    NSArray<NSString *> *flags = [sol bootArgumentsForSetup:setup profile:profile target:target];
    NSString *joined = [flags componentsJoinedByString:@" "];
    NSString *failure = STFailure([joined containsString:@"--passthrough gpu,hid"] &&
                                  [joined containsString:@"--translate-unsupported"],
                                  @"sol flags: %@", joined);
    if (failure) {
        return failure;
    }

    // On a stock simulator the helper is absent: booting must fail loudly.
    __block BOOL completed = NO;
    __block BOOL success = YES;
    __block NSError *bootError = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);

    [sol bootSetup:setup profile:profile target:target completion:^(BOOL ok, NSError *error) {
        completed = YES;
        success = ok;
        bootError = error;
        dispatch_semaphore_signal(semaphore);
    }];

    if (dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC))) != 0) {
        return @"boot never reported a result";
    }

#if TARGET_OS_SIMULATOR
    // The simulator build stubs the helper so the flow is testable; the boot
    // itself must still complete cleanly and report success.
    if (!completed || !success) {
        return [NSString stringWithFormat:@"the simulator boot stub failed (%@)",
                                          bootError.localizedDescription ?: @"no error"];
    }
    return nil;
#else
    failure = STFailure(completed && !success && bootError != nil,
                        @"boot without the helper must fail (completed=%d success=%d)",
                        completed, success);
    if (failure) {
        return failure;
    }
    return STFailure([bootError.localizedDescription containsString:@"Sim26Booter"],
                     @"unhelpful boot error: %@", bootError.localizedDescription);
#endif
}

@end
