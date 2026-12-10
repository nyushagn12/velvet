#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVRuntimeInspectionErrorDomain;

typedef NS_ENUM(NSInteger, VLVInspectionStatus) {
    /// The item is present and usable.
    VLVInspectionStatusPass = 0,
    /// The runtime boots but something is unusual (e.g. no shared cache).
    VLVInspectionStatusWarning,
    /// Booting cannot work until this is fixed.
    VLVInspectionStatusFailure,
};

/// One checked requirement of a `.simruntime` bundle.
@interface VLVInspectionItem : NSObject
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *detail;
@property (nonatomic, readonly) VLVInspectionStatus status;
+ (instancetype)itemWithTitle:(NSString *)title
                       detail:(NSString *)detail
                       status:(VLVInspectionStatus)status;
@end

/// Result of inspecting a runtime bundle against what `launchd_sim` needs.
///
/// A `.simruntime` is only bootable when it carries the simulator's launchd and
/// dyld inside `Contents/Resources/RuntimeRoot`. Velvet checks that before it
/// spawns the helper so a truncated or wrong-platform download fails with a
/// specific message instead of an opaque helper error.
@interface VLVRuntimeInspection : NSObject

@property (nonatomic, copy, readonly) NSString *runtimePath;
/// `Contents/Resources/RuntimeRoot`, even when it does not exist.
@property (nonatomic, copy, readonly) NSString *runtimeRoot;
@property (nonatomic, copy, readonly, nullable) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly, nullable) NSString *runtimeVersion;
@property (nonatomic, copy, readonly, nullable) NSString *platformName;
@property (nonatomic, copy, readonly) NSArray<VLVInspectionItem *> *items;

/// YES when no item failed.
@property (nonatomic, readonly, getter=isBootable) BOOL bootable;
@property (nonatomic, copy, readonly) NSArray<VLVInspectionItem *> *failures;

+ (instancetype)inspectRuntimeAtPath:(NSString *)runtimePath;

/// Human readable summary of the first problem, for an error dialog.
- (NSString *)failureSummary;
/// Multi-line report, for the log and the diagnostics screen.
- (NSString *)reportText;

@end

NS_ASSUME_NONNULL_END
