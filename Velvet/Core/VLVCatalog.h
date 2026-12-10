#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A selectable simulator OS target defined in Resources/catalog.json.
@interface VLVSimulatorTarget : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *version;
@property (nonatomic, copy, readonly) NSString *notes;
/// Remote payload URL. nil or empty when no source is configured.
@property (nonatomic, copy, readonly, nullable) NSString *sourceURL;
/// Expected lowercase SHA-256, optional.
@property (nonatomic, copy, readonly, nullable) NSString *sha256;
/// Expected payload size in bytes, 0 when unknown.
@property (nonatomic, readonly) long long expectedSize;
/// Engine that must be used for this target (e.g. @"sol"), or nil for any.
@property (nonatomic, copy, readonly, nullable) NSString *requiredEngine;
@property (nonatomic, readonly, getter=isExperimental) BOOL experimental;

/// e.g. "iOS 26.0 · 6.4 GB".
- (NSString *)detailText;
@end

/// A device profile reported to the simulator.
@interface VLVDeviceProfile : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *notes;
@property (nonatomic, readonly, getter=isExperimental) BOOL experimental;

/// e.g. "iPhone 8 Plus · iPhone10,2".
- (NSString *)detailText;
@end

@interface VLVCatalog : NSObject

+ (NSArray<VLVSimulatorTarget *> *)targets;
+ (NSArray<VLVDeviceProfile *> *)profiles;
+ (nullable VLVSimulatorTarget *)targetWithIdentifier:(NSString *)identifier;
+ (nullable VLVDeviceProfile *)profileWithIdentifier:(NSString *)identifier;

@end

NS_ASSUME_NONNULL_END
