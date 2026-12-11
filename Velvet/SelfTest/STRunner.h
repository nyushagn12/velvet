#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, STStatus) {
    STStatusPass = 0,
    STStatusFail,
    STStatusSkip,
};

@interface STTestResult : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) STStatus status;
@property (nonatomic, copy, nullable) NSString *detail;
@property (nonatomic) NSTimeInterval duration;
@end

/// Runs the payload pipeline against the real Velvet sources: downloads over a
/// loopback HTTP server, ZIP extraction, the state store, engine preparation
/// and the boot contract. No jailbreak and no real runtime are required.
@interface STRunner : NSObject

+ (void)runAllWithCompletion:(void (^)(NSArray<STTestResult *> *results))completion;

/// The last run's journal entry: `name`, `index`, `state` (`running` or
/// `finished`) and `pid`. Written before each test, so it still exists when a
/// test takes the app down and the log never gets flushed.
+ (nullable NSDictionary<NSString *, id> *)lastJournalEntry;

@end

NS_ASSUME_NONNULL_END
