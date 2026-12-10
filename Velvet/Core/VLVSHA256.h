#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Streaming SHA-256 for payload verification. Never loads the whole file.
@interface VLVSHA256 : NSObject

/// Lowercase hex digest, or nil when the file cannot be read.
+ (nullable NSString *)hashOfFileAtPath:(NSString *)path;

/// Lowercase hex digest of in-memory data.
+ (NSString *)hashOfData:(NSData *)data;

@end

NS_ASSUME_NONNULL_END
