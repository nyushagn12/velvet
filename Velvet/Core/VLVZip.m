#import "VLVZip.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import <zlib.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *const VLVZipErrorDomain = @"com.hxrizxn.velvet.zip";

typedef NS_ENUM(NSInteger, VLVZipErrorCode) {
    VLVZipErrorMalformed = 1,
    VLVZipErrorUnsupported = 2,
    VLVZipErrorIO = 3,
    VLVZipErrorUnsafePath = 4,
};

static NSError *VLVZipError(VLVZipErrorCode code, NSString *message)
{
    return [NSError errorWithDomain:VLVZipErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

static uint16_t VLVReadU16(const uint8_t *bytes)
{
    return (uint16_t)(bytes[0] | (bytes[1] << 8));
}

static uint32_t VLVReadU32(const uint8_t *bytes)
{
    return (uint32_t)bytes[0] | ((uint32_t)bytes[1] << 8) | ((uint32_t)bytes[2] << 16) |
           ((uint32_t)bytes[3] << 24);
}

static uint64_t VLVReadU64(const uint8_t *bytes)
{
    return (uint64_t)VLVReadU32(bytes) | ((uint64_t)VLVReadU32(bytes + 4) << 32);
}

@interface VLVZipEntry : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) uint16_t method;
@property (nonatomic) uint16_t flags;
@property (nonatomic) uint32_t crc;
@property (nonatomic) uint64_t compressedSize;
@property (nonatomic) uint64_t uncompressedSize;
@property (nonatomic) uint64_t localHeaderOffset;
@property (nonatomic) uint32_t externalAttributes;
@end


@implementation VLVZipEntry
@end


@interface VLVZipFile : NSObject
@property (nonatomic, strong) NSFileHandle *handle;
@property (nonatomic) unsigned long long size;

- (nullable NSData *)readAtOffset:(uint64_t)offset length:(NSUInteger)length;
- (nullable NSData *)readUpTo:(NSUInteger)length;
@end

@implementation VLVZipFile

- (nullable NSData *)readAtOffset:(uint64_t)offset length:(NSUInteger)length
{
    if (offset >= self.size) {
        return nil;
    }
    @try {
        [self.handle seekToFileOffset:offset];
        return [self.handle readDataOfLength:length];
    } @catch (NSException *exception) {
        return nil;
    }
}

- (nullable NSData *)readUpTo:(NSUInteger)length
{
    @try {
        return [self.handle readDataOfLength:length];
    } @catch (NSException *exception) {
        return nil;
    }
}

@end

@interface VLVZip (Private)
+ (BOOL)locateCentralDirectory:(VLVZipFile *)file
                         count:(uint64_t *)count
                        offset:(uint64_t *)offset;
+ (void)applyZip64FieldsToEntry:(VLVZipEntry *)entry extra:(nullable NSData *)extra;
+ (nullable NSString *)safeRelativePathForEntryName:(NSString *)name;
+ (BOOL)extractEntry:(VLVZipEntry *)entry
            fromFile:(VLVZipFile *)file
       intoDirectory:(NSString *)destination
               error:(NSError *_Nullable *_Nullable)error;
+ (BOOL)dataOffsetForEntry:(VLVZipEntry *)entry
                      file:(VLVZipFile *)file
                    offset:(uint64_t *)offset;
+ (nullable NSData *)inflateEntry:(VLVZipEntry *)entry
                            file:(VLVZipFile *)file
                      dataOffset:(uint64_t)offset
                          toPath:(nullable NSString *)path
                           error:(NSError *_Nullable *_Nullable)error;
@end

@implementation VLVZip

+ (BOOL)extractArchiveAtPath:(NSString *)archivePath
                 toDirectory:(NSString *)destination
                       error:(NSError *_Nullable *_Nullable)error
{
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:archivePath];
    if (handle == nil) {
        if (error) {
            *error = VLVZipError(VLVZipErrorIO, @"The archive could not be opened.");
        }
        return NO;
    }

    VLVZipFile *file = [[VLVZipFile alloc] init];
    file.handle = handle;
    file.size = [[[NSFileManager defaultManager] attributesOfItemAtPath:archivePath error:NULL] fileSize];

    if (!VLVEnsureDirectory(destination, error)) {
        [handle closeFile];
        return NO;
    }

    uint64_t entryCount = 0;
    uint64_t centralOffset = 0;
    if (![self locateCentralDirectory:file count:&entryCount offset:&centralOffset]) {
        [handle closeFile];
        if (error) {
            *error = VLVZipError(VLVZipErrorMalformed, @"Not a valid ZIP archive (no central directory).");
        }
        return NO;
    }

    VLVLog(@"Zip: %llu entries, central directory at %llu.",
           (unsigned long long)entryCount, (unsigned long long)centralOffset);

    uint64_t cursor = centralOffset;
    for (uint64_t index = 0; index < entryCount; index++) {
        @autoreleasepool {
            NSData *header = [file readAtOffset:cursor length:46];
            if (header.length < 46 || VLVReadU32(header.bytes) != 0x02014b50) {
                if (error) {
                    *error = VLVZipError(VLVZipErrorMalformed, @"Corrupt central directory.");
                }
                [handle closeFile];
                return NO;
            }

            const uint8_t *bytes = header.bytes;
            VLVZipEntry *entry = [[VLVZipEntry alloc] init];
            entry.flags = VLVReadU16(bytes + 8);
            entry.method = VLVReadU16(bytes + 10);
            entry.crc = VLVReadU32(bytes + 16);
            entry.compressedSize = VLVReadU32(bytes + 20);
            entry.uncompressedSize = VLVReadU32(bytes + 24);
            uint16_t nameLength = VLVReadU16(bytes + 28);
            uint16_t extraLength = VLVReadU16(bytes + 30);
            uint16_t commentLength = VLVReadU16(bytes + 32);
            entry.externalAttributes = VLVReadU32(bytes + 38);
            entry.localHeaderOffset = VLVReadU32(bytes + 42);

            NSData *nameData = [file readAtOffset:cursor + 46 length:nameLength];
            NSString *name = [[NSString alloc] initWithData:nameData encoding:NSUTF8StringEncoding];
            if (name.length == 0) {
                name = [[NSString alloc] initWithData:nameData encoding:NSISOLatin1StringEncoding];
            }
            entry.name = name ?: @"";

            NSData *extraData = [file readAtOffset:cursor + 46 + nameLength length:extraLength];
            [self applyZip64FieldsToEntry:entry extra:extraData];

            cursor += 46 + nameLength + extraLength + commentLength;

            if (![self extractEntry:entry fromFile:file intoDirectory:destination error:error]) {
                [handle closeFile];
                return NO;
            }
        }
    }

    [handle closeFile];
    return YES;
}

+ (BOOL)locateCentralDirectory:(VLVZipFile *)file count:(uint64_t *)count offset:(uint64_t *)offset
{
    NSUInteger searchLength = (NSUInteger)MIN((unsigned long long)70000, file.size);
    uint64_t searchStart = file.size - searchLength;
    NSData *tail = [file readAtOffset:searchStart length:searchLength];
    if (tail.length < 22) {
        return NO;
    }

    const uint8_t *bytes = tail.bytes;
    NSInteger found = -1;
    for (NSInteger i = (NSInteger)tail.length - 22; i >= 0; i--) {
        if (VLVReadU32(bytes + i) == 0x06054b50) {
            found = i;
            break;
        }
    }
    if (found < 0) {
        return NO;
    }

    uint64_t entries = VLVReadU16(bytes + found + 10);
    uint64_t directoryOffset = VLVReadU32(bytes + found + 16);

    if (entries == 0xFFFF || directoryOffset == 0xFFFFFFFF) {
        NSInteger locator = -1;
        for (NSInteger i = found - 20; i >= 0; i--) {
            if (VLVReadU32(bytes + i) == 0x07064b50) {
                locator = i;
                break;
            }
        }
        if (locator >= 0) {
            uint64_t zip64Offset = VLVReadU64(bytes + locator + 8);
            NSData *record = [file readAtOffset:zip64Offset length:56];
            if (record.length >= 56 && VLVReadU32(record.bytes) == 0x06064b50) {
                entries = VLVReadU64(record.bytes + 32);
                directoryOffset = VLVReadU64(record.bytes + 48);
            }
        }
    }

    *count = entries;
    *offset = directoryOffset;
    return entries > 0 && directoryOffset < file.size;
}

+ (void)applyZip64FieldsToEntry:(VLVZipEntry *)entry extra:(nullable NSData *)extra
{
    if (extra.length < 4) {
        return;
    }
    const uint8_t *bytes = extra.bytes;
    NSUInteger cursor = 0;
    while (cursor + 4 <= extra.length) {
        uint16_t identifier = VLVReadU16(bytes + cursor);
        uint16_t length = VLVReadU16(bytes + cursor + 2);
        cursor += 4;
        if (cursor + length > extra.length) {
            break;
        }
        if (identifier == 0x0001) {
            NSUInteger field = cursor;
            if (entry.uncompressedSize == 0xFFFFFFFF && field + 8 <= cursor + length) {
                entry.uncompressedSize = VLVReadU64(bytes + field);
                field += 8;
            }
            if (entry.compressedSize == 0xFFFFFFFF && field + 8 <= cursor + length) {
                entry.compressedSize = VLVReadU64(bytes + field);
                field += 8;
            }
            if (entry.localHeaderOffset == 0xFFFFFFFF && field + 8 <= cursor + length) {
                entry.localHeaderOffset = VLVReadU64(bytes + field);
            }
            break;
        }
        cursor += length;
    }
}

+ (nullable NSString *)safeRelativePathForEntryName:(NSString *)name
{
    NSString *trimmed = [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    while ([trimmed hasPrefix:@"/"]) {
        trimmed = [trimmed substringFromIndex:1];
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [trimmed componentsSeparatedByString:@"/"]) {
        if (part.length == 0 || [part isEqualToString:@"."]) {
            continue;
        }
        if ([part isEqualToString:@".."]) {
            return nil;
        }
        [parts addObject:part];
    }
    return [parts componentsJoinedByString:@"/"];
}

+ (BOOL)extractEntry:(VLVZipEntry *)entry
            fromFile:(VLVZipFile *)file
       intoDirectory:(NSString *)destination
               error:(NSError *_Nullable *_Nullable)error
{
    if ((entry.flags & 0x0001) != 0) {
        if (error) {
            *error = VLVZipError(VLVZipErrorUnsupported, @"Encrypted ZIP entries are not supported.");
        }
        return NO;
    }
    if (entry.method != 0 && entry.method != 8) {
        if (error) {
            *error = VLVZipError(VLVZipErrorUnsupported,
                                 [NSString stringWithFormat:@"Unsupported compression method %u.",
                                                            entry.method]);
        }
        return NO;
    }

    NSString *relative = [self safeRelativePathForEntryName:entry.name];
    if (relative == nil) {
        // Payloads are never supposed to escape the destination: an archive
        // that tries is tampered with, so refuse it instead of partly
        // extracting it.
        VLVLog(@"Zip: refusing unsafe path %@.", entry.name);
        if (error) {
            *error = VLVZipError(VLVZipErrorUnsafePath,
                                 [NSString stringWithFormat:
                                     @"The archive contains an unsafe path (%@).", entry.name]);
        }
        return NO;
    }
    if (relative.length == 0) {
        return YES;
    }

    NSString *outputPath = [destination stringByAppendingPathComponent:relative];
    NSFileManager *fm = [NSFileManager defaultManager];
    uint16_t mode = (uint16_t)((entry.externalAttributes >> 16) & 0xFFFF);
    BOOL isDirectory = [entry.name hasSuffix:@"/"] || (mode & 0xF000) == 0x4000;
    BOOL isSymlink = (mode & 0xF000) == 0xA000;

    if (isDirectory) {
        return VLVEnsureDirectory(outputPath, error);
    }

    if (!VLVEnsureDirectory(outputPath.stringByDeletingLastPathComponent, error)) {
        return NO;
    }

    uint64_t dataOffset = 0;
    if (![self dataOffsetForEntry:entry file:file offset:&dataOffset]) {
        if (error) {
            *error = VLVZipError(VLVZipErrorMalformed,
                                 [NSString stringWithFormat:@"Corrupt local header for %@.", entry.name]);
        }
        return NO;
    }

    if (entry.compressedSize > file.size || dataOffset + entry.compressedSize > file.size) {
        if (error) {
            *error = VLVZipError(VLVZipErrorMalformed, @"Entry extends past the end of the archive.");
        }
        return NO;
    }

    if (isSymlink) {
        NSData *payload = [self inflateEntry:entry file:file dataOffset:dataOffset
                                      toPath:nil error:error];
        if (payload == nil) {
            return NO;
        }
        NSString *target = [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding];
        [fm removeItemAtPath:outputPath error:NULL];
        if (target.length == 0 || symlink(target.fileSystemRepresentation,
                                          outputPath.fileSystemRepresentation) != 0) {
            if (error) {
                *error = VLVZipError(VLVZipErrorIO,
                                     [NSString stringWithFormat:@"Could not create symlink %@.", relative]);
            }
            return NO;
        }
        return YES;
    }

    if ([fm fileExistsAtPath:outputPath]) {
        [fm removeItemAtPath:outputPath error:NULL];
    }
    if (![fm createFileAtPath:outputPath contents:nil attributes:nil]) {
        if (error) {
            *error = VLVZipError(VLVZipErrorIO,
                                 [NSString stringWithFormat:@"Could not create %@.", relative]);
        }
        return NO;
    }

    if ([self inflateEntry:entry file:file dataOffset:dataOffset toPath:outputPath error:error] == nil) {
        return NO;
    }

    if (mode != 0) {
        chmod(outputPath.fileSystemRepresentation, (mode_t)(mode & 0x0FFF));
    }
    return YES;
}

+ (BOOL)dataOffsetForEntry:(VLVZipEntry *)entry file:(VLVZipFile *)file offset:(uint64_t *)offset
{
    NSData *local = [file readAtOffset:entry.localHeaderOffset length:30];
    if (local.length < 30 || VLVReadU32(local.bytes) != 0x04034b50) {
        return NO;
    }
    uint16_t nameLength = VLVReadU16(local.bytes + 26);
    uint16_t extraLength = VLVReadU16(local.bytes + 28);
    *offset = entry.localHeaderOffset + 30 + nameLength + extraLength;
    return YES;
}

/// Streams one entry through zlib. Returns nil on failure. When toPath is nil
/// the decompressed bytes are returned (used for symlink targets only).
+ (nullable NSData *)inflateEntry:(VLVZipEntry *)entry
                            file:(VLVZipFile *)file
                      dataOffset:(uint64_t)offset
                          toPath:(nullable NSString *)path
                           error:(NSError *_Nullable *_Nullable)error
{
    NSFileHandle *output = nil;
    if (path != nil) {
        output = [NSFileHandle fileHandleForWritingAtPath:path];
        if (output == nil) {
            if (error) {
                *error = VLVZipError(VLVZipErrorIO, @"Could not open the output file.");
            }
            return nil;
        }
    }

    NSMutableData *collected = path == nil ? [NSMutableData data] : nil;
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (entry.method == 8 && inflateInit2(&stream, -MAX_WBITS) != Z_OK) {
        [output closeFile];
        if (error) {
            *error = VLVZipError(VLVZipErrorIO, @"Could not initialise zlib.");
        }
        return nil;
    }

    uint64_t remaining = entry.compressedSize;
    uint8_t inputBuffer[64 * 1024];
    uint8_t outputBuffer[64 * 1024];
    uint64_t written = 0;
    BOOL ok = YES;

    @try {
        [file.handle seekToFileOffset:offset];
        while (remaining > 0 && ok) {
            NSUInteger want = (NSUInteger)MIN((uint64_t)sizeof(inputBuffer), remaining);
            NSData *chunk = [file.handle readDataOfLength:want];
            if (chunk.length == 0) {
                ok = NO;
                break;
            }
            remaining -= chunk.length;

            if (entry.method == 0) {
                if (output) {
                    [output writeData:chunk];
                } else {
                    [collected appendData:chunk];
                }
                written += chunk.length;
                continue;
            }

            stream.next_in = (Bytef *)chunk.bytes;
            stream.avail_in = (uInt)chunk.length;
            while (stream.avail_in > 0) {
                stream.next_out = outputBuffer;
                stream.avail_out = (uInt)sizeof(outputBuffer);
                int status = inflate(&stream, Z_NO_FLUSH);
                if (status != Z_OK && status != Z_STREAM_END) {
                    ok = NO;
                    break;
                }
                NSUInteger produced = sizeof(outputBuffer) - stream.avail_out;
                if (produced > 0) {
                    NSData *data = [NSData dataWithBytes:outputBuffer length:produced];
                    if (output) {
                        [output writeData:data];
                    } else {
                        [collected appendData:data];
                    }
                    written += produced;
                }
                if (status == Z_STREAM_END) {
                    break;
                }
            }
        }
    } @catch (NSException *exception) {
        ok = NO;
    }

    if (entry.method == 8) {
        inflateEnd(&stream);
    }
    [output closeFile];

    if (!ok) {
        if (path != nil) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
        }
        if (error) {
            *error = VLVZipError(VLVZipErrorIO,
                                 [NSString stringWithFormat:@"Could not extract %@.", entry.name]);
        }
        return nil;
    }

    if (entry.uncompressedSize > 0 && written != entry.uncompressedSize) {
        if (path != nil) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
        }
        if (error) {
            *error = VLVZipError(VLVZipErrorMalformed,
                                 [NSString stringWithFormat:@"Size mismatch while extracting %@.", entry.name]);
        }
        return nil;
    }

    return path == nil ? collected : (NSData *)[NSData data];
}

@end
