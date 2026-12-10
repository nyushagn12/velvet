#import <Foundation/Foundation.h>

@class VLVSimulatorTarget;
@class VLVDeviceProfile;
@class VLVSetupRecord;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVEngineErrorDomain;

/// Base class for the swappable sim26booter backends. Engines are stateless
/// value objects; all work happens through the methods below.
@interface VLVEngine : NSObject

/// Solarium, Legacy, Sol (in that order).
+ (NSArray<VLVEngine *> *)allEngines;
+ (nullable VLVEngine *)engineWithIdentifier:(NSString *)identifier;

@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *displayName;
/// One line shown under the engine name.
@property (nonatomic, copy, readonly) NSString *summary;
@property (nonatomic, readonly, getter=isExperimental) BOOL experimental;
@property (nonatomic, copy, readonly) NSArray<NSString *> *supportedTargetIDs;

- (BOOL)supportsTarget:(VLVSimulatorTarget *)target;

/// Copies/unpacks the payload into `destination`, locates the .simruntime,
/// validates it and writes the engine overlay. Blocking: call from a
/// background queue. On success `runtimePath` receives the .simruntime bundle.
- (BOOL)preparePayloadAtPath:(NSString *)payloadPath
                      target:(VLVSimulatorTarget *)target
                     profile:(VLVDeviceProfile *)profile
                 destination:(NSString *)destination
                 runtimePath:(NSString *_Nullable *_Nullable)runtimePath
                       error:(NSError *_Nullable *_Nullable)error;

/// Spawns the boot helper for a prepared runtime. completion is delivered on
/// the main queue.
- (BOOL)bootSetup:(VLVSetupRecord *)setup
          profile:(VLVDeviceProfile *)profile
           target:(VLVSimulatorTarget *)target
      completion:(void (^)(BOOL success, NSError *_Nullable error))completion;

/// Extra flags appended to the boot contract arguments.
- (NSArray<NSString *> *)bootArgumentsForSetup:(VLVSetupRecord *)setup
                                       profile:(VLVDeviceProfile *)profile
                                        target:(VLVSimulatorTarget *)target;

- (instancetype)initWithIdentifier:(NSString *)identifier
                       displayName:(NSString *)displayName
                           summary:(NSString *)summary
                      experimental:(BOOL)experimental
                  supportedTargets:(NSArray<NSString *> *)supportedTargets NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

@end

/// Hooks for concrete engines.
@interface VLVEngine (Subclassing)

/// Extra metadata merged into the runtime overlay.
- (NSDictionary<NSString *, id> *)overlayInfoForTarget:(VLVSimulatorTarget *)target
                                                profile:(VLVDeviceProfile *)profile;

@end

NS_ASSUME_NONNULL_END
