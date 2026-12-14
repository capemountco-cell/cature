#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block` and returns the Objective-C exception it raised, or nil.
/// AVFoundation reports invalid capture requests by raising NSException, which Swift
/// cannot catch: without this, a camera call made in an unexpected state ends the app.
NSException * _Nullable CatureCatchException(NS_NOESCAPE void (^block)(void));

NS_ASSUME_NONNULL_END
