#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVZipErrorDomain;

/// Minimal streaming ZIP extractor (stored + deflate, ZIP64 aware).
/// Used when no `unzip` binary is available on the device. Never loads a whole
/// entry into memory, so multi-gigabyte runtime archives are safe.
@interface VLVZip : NSObject

+ (BOOL)extractArchiveAtPath:(NSString *)archivePath
                 toDirectory:(NSString *)destination
                       error:(NSError *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END
