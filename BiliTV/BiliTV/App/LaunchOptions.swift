import Foundation

/// Launch arguments. They let every screen be reached in the simulator without a remote, which is
/// how screens are screenshotted and checked (see `docs/design/ARCHITECTURE.md`).
///
/// - `-useMocks`: offline mock services and the mock catalog. Add `-loggedOut` to start signed out.
/// - `-tab <case>`: start on that sidebar tab (an `AppTab` raw value, for example `-tab popular`).
/// - `-route <spec>`: open a destination on top of the starting tab:
///   `gallery`, `uploader:<mid>`, `video:<bvid>`, `play:<bvid>`, `season:<id>`, `zone:<id>`,
///   `live:<roomid>`, `login`.
/// - Features may read their own arguments with ``value(_:)`` and ``flag(_:)``.
enum LaunchOptions {
    enum LaunchRoute: Equatable {
        case gallery
        case uploader(Int)
        case video(String)
        case play(String)
        case season(Int)
        case zone(Int)
        case live(Int)
        case login
    }

    static let arguments = ProcessInfo.processInfo.arguments

    static func flag(_ name: String) -> Bool { arguments.contains(name) }

    /// The argument that follows `name`, if any.
    static func value(_ name: String) -> String? {
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static var useMocks: Bool { flag("-useMocks") }

    static var initialTab: AppTab? { value("-tab").flatMap(AppTab.init(rawValue:)) }

    static var route: LaunchRoute? {
        guard let spec = value("-route") else { return nil }
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "gallery": return .gallery
        case "login": return .login
        case "uploader": return Int(argument).map(LaunchRoute.uploader)
        case "video": return argument.isEmpty ? nil : .video(argument)
        case "play": return argument.isEmpty ? nil : .play(argument)
        case "season": return Int(argument).map(LaunchRoute.season)
        case "zone": return Int(argument).map(LaunchRoute.zone)
        case "live": return Int(argument).map(LaunchRoute.live)
        default: return nil
        }
    }
}
