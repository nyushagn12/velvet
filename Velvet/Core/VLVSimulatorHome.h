#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVSimulatorHomeErrorDomain;

/// On-disk stand-in for a CoreSimulator device.
///
/// A runtime bundle is not enough to boot: `launchd_sim` also needs a writable
/// device home (Containers, Media, tmp, var/run) and a bootstrap job dictionary
/// that gives the simulated system its identity and environment. CoreSimulator
/// keeps those under `~/Library/Developer/CoreSimulator/Devices/<UDID>/data`;
/// Velvet keeps them next to the prepared runtime instead.
///
/// The plist layout follows the job dictionary CoreSimulator submits to launchd
/// (see Sim26Booter's `SimBootProcess.md`): Label, Program/ProgramArguments,
/// MachServices and the `SIMULATOR_*` environment.
@interface VLVSimulatorHome : NSObject

/// `<setup directory>/Device`.
@property (nonatomic, copy, readonly) NSString *path;
/// `<path>/data` — the simulated device's root.
@property (nonatomic, copy, readonly) NSString *dataPath;
/// `<data>/var/run/launchd_bootstrap.plist`.
@property (nonatomic, copy, readonly) NSString *bootstrapPath;

@property (nonatomic, copy, readonly) NSString *udid;
@property (nonatomic, copy, readonly) NSString *deviceName;
@property (nonatomic, copy, readonly) NSString *targetVersion;

/// `udid` is stable for the same directory, so repeated boots reuse one device.
+ (instancetype)homeInDirectory:(NSString *)directory
                   deviceName:(NSString *)deviceName
                  targetVersion:(NSString *)version;

/// Creates the directory tree and writes the bootstrap plist.
- (BOOL)prepareWithRuntimeRoot:(NSString *)runtimeRoot
               modelIdentifier:(NSString *)modelIdentifier
                         error:(NSError *_Nullable *_Nullable)error;

/// The `SIMULATOR_*` variables handed to the helper (no DYLD_*, which must not
/// leak into the helper process itself).
- (NSDictionary<NSString *, NSString *> *)environmentWithRuntimeRoot:(NSString *)runtimeRoot
                                                      modelIdentifier:(NSString *)modelIdentifier;

/// Multi-line description of what was created, for the log.
- (NSString *)reportText;

@end

NS_ASSUME_NONNULL_END
