#import "MTAssessmentMode.h"
#import <dlfcn.h>
#import <objc/runtime.h>

NSErrorDomain const MTAssessmentModeErrorDomain = @"dev.menutuck.AssessmentMode";

static NSString *const kFrameworkPath =
    @"/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore";

// Selector declarations only, so the compiler knows the signatures. Nothing is linked.
@protocol MTMBConfiguration <NSObject>
- (instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
                  allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers;
@end

@protocol MTMBAssertion <NSObject>
- (void)activateWithConfiguration:(id)configuration completionHandler:(void (^)(NSError *_Nullable))handler;
- (void)invalidate;
@end

static Class MTConfigurationClass(void);
static Class MTAssertionClass(void);

// Several active assertions combine as the union of their allow-lists (observed on macOS 27.2:
// with one assertion hiding X and another hiding Y, both X and Y were shown). So swapping one
// assertion for another is flicker-free only if the old one stays active until the new one has
// been applied: while both are active the bar shows the less restrictive of the two, i.e. no
// item that either state would hide flashes in. Releasing the old one first leaves a moment with
// no assertion at all, when every hidden item briefly reappears.
@implementation MTAssessmentModeSession {
    id<MTMBAssertion> _active;   // applied
    id<MTMBAssertion> _pending;  // requested, not yet applied
}

+ (BOOL)isAvailable {
    Class configuration = MTConfigurationClass();
    Class assertion = MTAssertionClass();
    return configuration && assertion
        && [configuration instancesRespondToSelector:@selector(initWithAllowedSystemItems:allowedBundleIdentifiers:)]
        && [assertion instancesRespondToSelector:@selector(activateWithConfiguration:completionHandler:)]
        && [assertion instancesRespondToSelector:@selector(invalidate)];
}

- (BOOL)isActive {
    return _active != nil || _pending != nil;
}

- (void)activateWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
              allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
                            completion:(void (^)(NSError *_Nullable))completion {
    void (^finish)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    };
    if (!MTAssessmentModeSession.isAvailable) {
        finish([NSError errorWithDomain:MTAssessmentModeErrorDomain code:1
                               userInfo:@{NSLocalizedDescriptionKey: @"MenuBarClientCore assessment mode is unavailable on this macOS."}]);
        return;
    }

    id configuration = [(id<MTMBConfiguration>)[MTConfigurationClass() alloc]
        initWithAllowedSystemItems:systemItems ?: @[]
          allowedBundleIdentifiers:bundleIdentifiers ?: @[]];
    id<MTMBAssertion> assertion = [[MTAssertionClass() alloc] init];
    if (!configuration || !assertion) {
        finish([NSError errorWithDomain:MTAssessmentModeErrorDomain code:2
                               userInfo:@{NSLocalizedDescriptionKey: @"Could not create the assessment-mode objects."}]);
        return;
    }

    // A request that has not been applied yet affects nothing on screen, so a newer request can
    // simply supersede it. The applied one stays until its successor is applied.
    MTInvalidate(_pending);
    _pending = assertion;
    __weak MTAssessmentModeSession *weakSelf = self;
    @try {
        [assertion activateWithConfiguration:configuration completionHandler:^(NSError *_Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                MTAssessmentModeSession *strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_pending != assertion) {
                    // Superseded or session gone: this assertion must not linger.
                    MTInvalidate(assertion);
                    return;
                }
                strongSelf->_pending = nil;
                if (error) return;  // keep the previously applied state
                id<MTMBAssertion> previous = strongSelf->_active;
                strongSelf->_active = assertion;
                MTInvalidate(previous);
            });
            finish(error);
        }];
    } @catch (NSException *exception) {
        if (_pending == assertion) _pending = nil;
        finish([NSError errorWithDomain:MTAssessmentModeErrorDomain code:3
                               userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: exception.name}]);
    }
}

- (void)invalidate {
    MTInvalidate(_pending);
    MTInvalidate(_active);
    _pending = nil;
    _active = nil;
}

static void MTInvalidate(id<MTMBAssertion> assertion) {
    if (!assertion) return;
    @try { [assertion invalidate]; } @catch (__unused NSException *exception) {}
}

- (void)dealloc {
    [self invalidate];
}

@end

static void MTLoadFramework(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen(kFrameworkPath.fileSystemRepresentation, RTLD_LAZY | RTLD_LOCAL); });
}

static Class MTConfigurationClass(void) {
    MTLoadFramework();
    return NSClassFromString(@"MBAssessmentModeConfiguration");
}

static Class MTAssertionClass(void) {
    MTLoadFramework();
    return NSClassFromString(@"MBAssessmentModeAssertion");
}
