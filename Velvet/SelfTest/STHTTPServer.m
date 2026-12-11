#import "STHTTPServer.h"
#import "VLVLog.h"

#import <arpa/inet.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <sys/socket.h>
#import <unistd.h>
#import <fcntl.h>

static NSString *const STHTTPErrorDomain = @"com.hxrizxn.velvet.selftest.http";
static const NSUInteger STHTTPChunkSize = 64 * 1024;

/// usleep(3) returns immediately when a signal interrupts it, which would make
/// throttled transfers run at full speed. nanosleep continues the remainder.
static void STSleep(NSTimeInterval seconds)
{
    if (seconds <= 0) {
        return;
    }
    struct timespec remaining;
    remaining.tv_sec = (time_t)seconds;
    remaining.tv_nsec = (long)((seconds - (double)remaining.tv_sec) * 1e9);
    while (nanosleep(&remaining, &remaining) != 0 && errno == EINTR) {
    }
}

@interface STHTTPServer ()
@property (nonatomic, copy, readwrite, nullable) NSString *rootDirectory;
@property (nonatomic, readwrite) NSUInteger port;
@property (nonatomic, readwrite) NSUInteger rangeRequestCount;
@property (nonatomic, readwrite) NSUInteger requestCount;
@property (nonatomic) int listenFD;
@property (nonatomic) BOOL running;
@property (nonatomic, copy, readwrite, nullable) NSString *lastErrorDescription;
@property (nonatomic, readwrite) NSUInteger acceptCount;
@property (nonatomic, strong, nullable) dispatch_semaphore_t stopSignal;
@end

@implementation STHTTPServer

- (instancetype)init
{
    self = [super init];
    if (self) {
        _listenFD = -1;
    }
    return self;
}

- (void)dealloc
{
    [self stop];
}

- (NSString *)baseURLString
{
    if (self.port == 0) {
        return nil;
    }
    return [NSString stringWithFormat:@"http://127.0.0.1:%lu", (unsigned long)self.port];
}

#pragma mark - Lifecycle

- (BOOL)startWithDirectory:(NSString *)directory error:(NSError *_Nullable *_Nullable)error
{
    [self stop];
    self.rootDirectory = directory;

    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        if (error) {
            *error = [self errorWithCode:errno message:@"Could not create the test server socket."];
        }
        return NO;
    }

    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(0);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        close(fd);
        if (error) {
            *error = [self errorWithCode:errno message:@"Could not bind the test server."];
        }
        return NO;
    }
    if (listen(fd, 8) != 0) {
        close(fd);
        if (error) {
            *error = [self errorWithCode:errno message:@"Could not listen on the test server."];
        }
        return NO;
    }

    socklen_t length = sizeof(address);
    if (getsockname(fd, (struct sockaddr *)&address, &length) != 0) {
        close(fd);
        if (error) {
            *error = [self errorWithCode:errno message:@"Could not read the test server port."];
        }
        return NO;
    }

    self.listenFD = fd;
    self.port = ntohs(address.sin_port);
    self.running = YES;
    self.stopSignal = dispatch_semaphore_create(0);

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self acceptLoop];
    });
    return YES;
}

- (void)stop
{
    if (!self.running) {
        return;
    }
    self.running = NO;

    dispatch_semaphore_t signal = self.stopSignal;
    [self wakeListener];
    if (signal != nil) {
        dispatch_semaphore_wait(signal, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)));
        self.stopSignal = nil;
    }
}

/// accept() does not return when another thread closes the listening socket, so
/// the listener would keep a stale descriptor number that a future socket can
/// inherit. A throwaway connection makes accept() return and the loop then
/// closes its own descriptor.
- (void)wakeListener
{
    NSUInteger port = self.port;
    if (port == 0) {
        return;
    }
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return;
    }
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons((uint16_t)port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    connect(fd, (struct sockaddr *)&address, sizeof(address));
    close(fd);
}

- (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message
{
    return [NSError errorWithDomain:STHTTPErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

- (NSString *)diagnostics
{
    return [NSString stringWithFormat:@"port=%lu fd=%d running=%d accepts=%lu requests=%lu last=%@",
                                      (unsigned long)self.port, self.listenFD, self.running,
                                      (unsigned long)self.acceptCount,
                                      (unsigned long)self.requestCount,
                                      self.lastErrorDescription ?: @"none"];
}

#pragma mark - Serving

- (void)acceptLoop
{
    int listener = self.listenFD;

    while (self.running) {
        int client = accept(listener, NULL, NULL);
        if (client < 0) {
            if (!self.running) {
                break;
            }
            int failure = errno;
            if (failure == EINTR) {
                continue;
            }
            self.lastErrorDescription = [NSString stringWithFormat:@"accept failed: %s", strerror(failure)];
            VLVLog(@"Self-test server: %@", self.lastErrorDescription);
            if (failure == EBADF || failure == EINVAL) {
                break;
            }
            continue;
        }

        if (!self.running) {
            close(client);
            break;
        }

        self.acceptCount = self.acceptCount + 1;
        int yes = 1;
        setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
        // The download under test is deliberately cancelled mid-transfer, so the
        // peer closes a socket this handler is still writing to. Without this,
        // `send` raises SIGPIPE and terminates the whole app.
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        @try {
            [self handleClient:client];
        } @catch (NSException *exception) {
            self.lastErrorDescription = [NSString stringWithFormat:@"handler raised %@: %@",
                                                                   exception.name, exception.reason];
            VLVLog(@"Self-test server: %@", self.lastErrorDescription);
        }
        shutdown(client, SHUT_RDWR);
        close(client);
    }

    shutdown(listener, SHUT_RDWR);
    close(listener);
    self.listenFD = -1;
    self.port = 0;

    dispatch_semaphore_t signal = self.stopSignal;
    if (signal != nil) {
        dispatch_semaphore_signal(signal);
    }
}

- (void)handleClient:(int)client
{
    NSData *request = [self readRequestFromClient:client];
    if (request.length == 0) {
        return;
    }

    NSString *head = [[NSString alloc] initWithData:request encoding:NSUTF8StringEncoding];
    if (head.length == 0) {
        return;
    }

    NSArray<NSString *> *lines = [head componentsSeparatedByString:@"\r\n"];
    NSArray<NSString *> *requestLine = [lines.firstObject componentsSeparatedByString:@" "];
    if (requestLine.count < 2) {
        [self sendText:@"HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n" toClient:client];
        return;
    }

    NSString *method = requestLine[0];
    NSString *rawPath = requestLine[1];

    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    for (NSUInteger index = 1; index < lines.count; index++) {
        NSString *line = lines[index];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) {
            continue;
        }
        NSString *key = [[line substringToIndex:colon.location] lowercaseString];
        NSString *value = [[line substringFromIndex:NSMaxRange(colon)]
                           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        headers[key] = value;
    }

    self.requestCount = self.requestCount + 1;

    NSString *rangeHeader = headers[@"range"];
    if (rangeHeader.length > 0) {
        self.rangeRequestCount = self.rangeRequestCount + 1;
    }

    if (![method isEqualToString:@"GET"] && ![method isEqualToString:@"HEAD"]) {
        [self sendText:@"HTTP/1.1 405 Method Not Allowed\r\nConnection: close\r\n\r\n" toClient:client];
        return;
    }

    NSString *path = rawPath;
    NSRange query = [path rangeOfString:@"?"];
    if (query.location != NSNotFound) {
        path = [path substringToIndex:query.location];
    }
    path = [path stringByRemovingPercentEncoding] ?: path;

    NSString *relative = [path stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    if ([relative containsString:@".."]) {
        [self sendText:@"HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n" toClient:client];
        return;
    }

    NSString *root = self.rootDirectory;
    NSString *full = relative.length > 0 ? [root stringByAppendingPathComponent:relative] : root;

    BOOL isDirectory = NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:full isDirectory:&isDirectory] || isDirectory) {
        [self sendText:@"HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n" toClient:client];
        return;
    }

    NSDictionary *attributes = [fm attributesOfItemAtPath:full error:NULL];
    unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:full];
    if (handle == nil) {
        [self sendText:@"HTTP/1.1 500 Internal Server Error\r\nConnection: close\r\n\r\n" toClient:client];
        return;
    }

    unsigned long long start = 0;
    BOOL partial = NO;
    if (rangeHeader.length > 0) {
        NSRange equals = [rangeHeader rangeOfString:@"="];
        if (equals.location != NSNotFound) {
            NSString *spec = [rangeHeader substringFromIndex:NSMaxRange(equals)];
            NSString *first = [[spec componentsSeparatedByString:@"-"] firstObject];
            start = strtoull(first.UTF8String, NULL, 10);
            if (start >= size) {
                NSString *response = [NSString stringWithFormat:
                    @"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */%llu\r\n"
                    @"Connection: close\r\n\r\n", size];
                [self sendText:response toClient:client];
                [handle closeFile];
                return;
            }
            partial = YES;
        }
    }

    unsigned long long length = size - start;
    NSMutableString *response = [NSMutableString string];
    [response appendFormat:@"HTTP/1.1 %@\r\n", partial ? @"206 Partial Content" : @"200 OK"];
    [response appendString:@"Content-Type: application/octet-stream\r\n"];
    [response appendFormat:@"Content-Length: %llu\r\n", length];
    [response appendString:@"Accept-Ranges: bytes\r\n"];
    // Validators are required for NSURLSession to hand back resumable data.
    [response appendString:@"Last-Modified: Wed, 01 Jan 2025 00:00:00 GMT\r\n"];
    [response appendFormat:@"ETag: \"st-%llu\"\r\n", size];
    [response appendString:@"Cache-Control: no-store\r\n"];
    [response appendString:@"Connection: close\r\n"];
    if (partial) {
        [response appendFormat:@"Content-Range: bytes %llu-%llu/%llu\r\n", start, size - 1, size];
    }
    [response appendString:@"\r\n"];

    [self sendText:response toClient:client];

    if ([method isEqualToString:@"HEAD"] || length == 0) {
        [handle closeFile];
        return;
    }

    [handle seekToFileOffset:start];
    unsigned long long remaining = length;
    while (remaining > 0) {
        @autoreleasepool {
            NSUInteger want = (NSUInteger)MIN((unsigned long long)STHTTPChunkSize, remaining);
            NSData *chunk = [handle readDataUpToLength:want error:NULL];
            if (chunk.length == 0) {
                break;
            }
            if (![self sendData:chunk toClient:client]) {
                break;
            }
            remaining -= chunk.length;
            STSleep(self.chunkDelay);
        }
    }
    [handle closeFile];
}

- (NSData *)readRequestFromClient:(int)client
{
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[4096];
    while (data.length < 16384) {
        ssize_t count = recv(client, buffer, sizeof(buffer), 0);
        if (count <= 0) {
            break;
        }
        [data appendBytes:buffer length:(NSUInteger)count];
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (text != nil && [text containsString:@"\r\n\r\n"]) {
            break;
        }
    }
    return data;
}

- (BOOL)sendText:(NSString *)text toClient:(int)client
{
    return [self sendData:[text dataUsingEncoding:NSUTF8StringEncoding] toClient:client];
}

- (BOOL)sendData:(NSData *)data toClient:(int)client
{
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t sent = send(client, bytes, remaining, 0);
        if (sent <= 0) {
            if (errno == EINTR) {
                continue;
            }
            return NO;
        }
        bytes += sent;
        remaining -= (NSUInteger)sent;
    }
    return YES;
}

@end
