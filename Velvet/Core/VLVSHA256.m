#import "VLVSHA256.h"
#import <CommonCrypto/CommonDigest.h>

@interface VLVSHA256 ()
+ (NSString *)hexStringForDigest:(const unsigned char *)digest;
@end

@implementation VLVSHA256

+ (NSString *)hashOfData:(NSData *)data
{
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [self hexStringForDigest:digest];
}

+ (nullable NSString *)hashOfFileAtPath:(NSString *)path
{
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (handle == nil) {
        return nil;
    }

    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);

    @try {
        while (YES) {
            @autoreleasepool {
                NSData *chunk = [handle readDataOfLength:1024 * 1024];
                if (chunk.length == 0) {
                    break;
                }
                CC_SHA256_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
            }
        }
    } @catch (NSException *exception) {
        [handle closeFile];
        return nil;
    }

    [handle closeFile];

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    return [self hexStringForDigest:digest];
}

+ (NSString *)hexStringForDigest:(const unsigned char *)digest
{
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

@end
