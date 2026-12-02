#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin bridge to the menu bar "assessment mode" in Apple's private MenuBarClientCore framework
/// (macOS 27). While a session is active, the system hides every menu bar item except the listed
/// system items and the items of the listed applications.
///
/// This is undocumented API: every entry point is looked up at run time and fails softly, so a
/// future macOS that removes or changes it makes `isAvailable` false instead of crashing.
@interface MTAssessmentModeSession : NSObject

/// True when the framework and both classes with the expected selectors are present.
@property (class, nonatomic, readonly) BOOL isAvailable;

/// Whether this session currently holds an activated assertion.
@property (nonatomic, readonly) BOOL isActive;

/// Starts (or replaces) the assertion.
/// - Parameters:
///   - systemItems: raw values of MenuBarClientCore's `MBSystemItemIdentifier` to keep visible.
///   - bundleIdentifiers: applications whose items stay visible.
///   - completion: called on the main queue; `error` is nil on success.
- (void)activateWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
              allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
                            completion:(void (^)(NSError *_Nullable error))completion;

/// Ends the assertion; all items return. Safe to call when inactive.
- (void)invalidate;

@end

/// MBSystemItemIdentifier raw values observed on macOS 27.2 (read from the framework itself).
typedef NS_ENUM(NSInteger, MTSystemItem) {
    MTSystemItemBattery = 0,
    MTSystemItemBluetooth = 1,
    MTSystemItemClock = 2,
    MTSystemItemDisplays = 3,
    MTSystemItemKeyboard = 4,
    MTSystemItemVolume = 5,
    MTSystemItemWiFi = 6,
    MTSystemItemScreenMirroring = 7,
    MTSystemItemControlCenter = 8,
};

FOUNDATION_EXPORT NSErrorDomain const MTAssessmentModeErrorDomain;

NS_ASSUME_NONNULL_END
