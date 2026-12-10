#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Loopback HTTP/1.1 file server used by the self-test suite. Serves one flat
/// directory, honours `Range: bytes=N-` so resume can be exercised, and can
/// throttle the body so a download is slow enough to cancel.
@interface STHTTPServer : NSObject

@property (nonatomic, copy, readonly, nullable) NSString *rootDirectory;
@property (nonatomic, readonly) NSUInteger port;
/// Seconds to pause after every 64 KiB chunk. 0 serves as fast as possible.
@property (nonatomic) NSTimeInterval chunkDelay;
/// Number of requests that carried a Range header.
@property (nonatomic, readonly) NSUInteger rangeRequestCount;
/// Number of requests served.
@property (nonatomic, readonly) NSUInteger requestCount;

@property (nonatomic, copy, readonly, nullable) NSString *baseURLString;
/// Last failure observed by the accept loop (errno text), for diagnostics.
@property (nonatomic, copy, readonly, nullable) NSString *lastErrorDescription;
/// Connections accepted since the listener started.
@property (nonatomic, readonly) NSUInteger acceptCount;

- (NSString *)diagnostics;

- (BOOL)startWithDirectory:(NSString *)directory error:(NSError *_Nullable *_Nullable)error;
/// Stops the listener and waits (briefly) for the accept thread to unwind, so a
/// closed descriptor can never be reused underneath a blocked accept().
- (void)stop;

@end

NS_ASSUME_NONNULL_END
