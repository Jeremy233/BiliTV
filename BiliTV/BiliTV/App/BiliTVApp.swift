import SwiftUI

@main
struct BiliTVApp: App {
    @State private var services = AppServices.makeDefault()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.services, services)
        }
    }
}

struct RootView: View {
    enum Tab: Hashable { case login, debugPlay, settings }

    @State private var selection: Tab = Self.initialTab

    /// `-tab login|play|settings` launch argument, handy for screenshots / UI debugging.
    private static var initialTab: Tab {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-tab"), i + 1 < args.count else { return .login }
        switch args[i + 1] {
        case "play": return .debugPlay
        case "settings": return .settings
        default: return .login
        }
    }

    var body: some View {
        TabView(selection: $selection) {
            LoginView()
                .tabItem { Label("Login", systemImage: "qrcode") }
                .tag(Tab.login)
            DebugPlayView()
                .tabItem { Label("Debug Play", systemImage: "play.rectangle") }
                .tag(Tab.debugPlay)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
    }
}

private struct ServicesKey: EnvironmentKey {
    static let defaultValue = AppServices.makeDefault()
}

extension EnvironmentValues {
    var services: AppServices {
        get { self[ServicesKey.self] }
        set { self[ServicesKey.self] = newValue }
    }
}
