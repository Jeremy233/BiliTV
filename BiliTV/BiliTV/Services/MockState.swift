import Foundation
import BiliKit

/// What `-state <loading|empty|error>` asks the mock services to simulate, so every state of every
/// screen can be opened directly: `-useMocks -tab history -state empty`. Signed out is `-loggedOut`.
///
/// Every mock load starts with `try await MockState.gate()` and returns no items when
/// `MockState.isEmpty` is true.
enum MockState: String {
    case loading, empty, error

    static let current = LaunchOptions.value("-state").flatMap(MockState.init(rawValue:))

    /// True when the mocks should return nothing.
    static var isEmpty: Bool { current == .empty }

    /// Does not return while `-state loading`, throws for `-state error`, and otherwise waits a
    /// moment so the loading state is seen on the way in.
    static func gate() async throws {
        switch current {
        case .loading: try await Task.sleep(for: .seconds(3600))
        case .error: throw BiliError.api(code: -500, message: "模拟的加载失败")
        case .empty, nil: try await Task.sleep(for: .milliseconds(200))
        }
    }
}
