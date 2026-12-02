import Foundation

/// Opt-in diagnostics. The app sets `handler` (e.g. to `print`) in debug builds; nil = silent.
/// Never log full CDN URLs (signed, account-bound) — hosts and byte ranges only.
public enum BTRLog {
    nonisolated(unsafe) public static var handler: (@Sendable (String) -> Void)?
    static func log(_ s: @autoclosure () -> String) { handler?(s()) }
}
