import Foundation

/// Swift face of `CatureCatchException`.
enum ObjC {
    /// Runs `body`; returns the Objective-C exception it raised instead of letting it end the app.
    @discardableResult
    static func attempt(_ body: () -> Void) -> NSException? { CatureCatchException(body) }
}
