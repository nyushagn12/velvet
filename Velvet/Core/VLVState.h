#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVStateDidChangeNotification;

/// A payload downloaded or imported for one target.
@interface VLVImageRecord : NSObject
@property (nonatomic, copy) NSString *targetID;
@property (nonatomic, copy) NSString *payloadPath;
@property (nonatomic) long long size;
@property (nonatomic, copy, nullable) NSString *sha256;
@property (nonatomic) NSTimeInterval downloadedAt;
@property (nonatomic, readonly) BOOL existsOnDisk;
@end

/// A runtime prepared by one engine for one target.
@interface VLVSetupRecord : NSObject
@property (nonatomic, copy) NSString *targetID;
@property (nonatomic, copy) NSString *engineID;
@property (nonatomic, copy) NSString *profileID;
@property (nonatomic, copy) NSString *runtimePath;
@property (nonatomic) NSTimeInterval completedAt;
@property (nonatomic, readonly) BOOL existsOnDisk;
@end

/// Small JSON-backed store for selections, downloads and prepared runtimes.
/// Mutate on the main thread.
@interface VLVState : NSObject

+ (instancetype)shared;

@property (nonatomic, copy) NSString *activeTargetID;
@property (nonatomic, copy) NSString *activeEngineID;
@property (nonatomic, copy) NSString *activeProfileID;

- (nullable VLVImageRecord *)imageForTarget:(NSString *)targetID;
- (void)setImageRecord:(VLVImageRecord *)record;
- (void)removeImageForTarget:(NSString *)targetID;

/// A download source the user entered for one target. The shipped catalog has
/// no URLs (runtime images are several gigabytes and live behind an Apple
/// login), so a pasted direct link is remembered here.
- (nullable NSString *)sourceURLForTarget:(NSString *)targetID;
- (void)setSourceURL:(nullable NSString *)sourceURL forTarget:(NSString *)targetID;

- (nullable VLVSetupRecord *)setupForTarget:(NSString *)targetID engine:(NSString *)engineID;
- (void)setSetupRecord:(VLVSetupRecord *)record;
- (void)removeSetupForTarget:(NSString *)targetID engine:(NSString *)engineID;
- (void)removeSetupsForTarget:(NSString *)targetID;
- (NSArray<VLVSetupRecord *> *)allSetups;

/// Combined size of every payload and runtime on disk.
- (unsigned long long)totalBytesOnDisk;

/// Drops records whose files no longer exist on disk.
- (void)reconcileWithDisk;

- (void)save;

@end

NS_ASSUME_NONNULL_END
