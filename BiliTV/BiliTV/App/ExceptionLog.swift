#if DEBUG
import Foundation

/// Debug builds: an Objective-C exception that ends the app is written to
/// `Library/Caches/last-exception.txt` before the app goes. The system's crash report has the stack
/// but not the exception's reason, which names what went wrong ("…was deallocated while key value
/// observers were still registered with it"). Fetch the file from the Apple TV with
/// `xcrun devicectl device copy from --domain-type appDataContainer`.
enum ExceptionLog {
    static func install() {
        NSSetUncaughtExceptionHandler { exception in
            let text = """
            \(Date())
            \(exception.name.rawValue): \(exception.reason ?? "")
            \(exception.callStackSymbols.joined(separator: "\n"))
            """
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            try? text.write(to: caches.appendingPathComponent("last-exception.txt"), atomically: true, encoding: .utf8)
        }
    }
}
#endif
