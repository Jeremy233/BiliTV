import SwiftUI

enum SettingsKeys {
    static let cdnMode = "settings.cdnMode"
    static let customHost = "settings.customHost"
    static let threadCount = "settings.threadCount"
    static let bufferAhead = "settings.bufferAheadSeconds"
    static let audioAcceleration = "settings.audioAcceleration"
    static let btrEnabled = "settings.btrEnabled"

    static func proxyConfiguration(_ defaults: UserDefaults = .standard) -> ProxyConfiguration {
        var config = ProxyConfiguration()
        if let raw = defaults.string(forKey: cdnMode), let mode = CDNMode(rawValue: raw) { config.cdnMode = mode }
        config.customHost = defaults.string(forKey: customHost) ?? ""
        config.threadCount = defaults.integer(forKey: threadCount)   // 0 / unset = auto
        let ahead = defaults.double(forKey: bufferAhead)
        if ahead > 0 { config.bufferAheadSeconds = ahead }
        if defaults.object(forKey: audioAcceleration) != nil { config.audioAcceleration = defaults.bool(forKey: audioAcceleration) }
        if defaults.object(forKey: btrEnabled) != nil { config.btrEnabled = defaults.bool(forKey: btrEnabled) }
        // `-btr off|on` launch argument (A/B runs) wins over the stored setting.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-btr"), i + 1 < args.count { config.btrEnabled = args[i + 1].lowercased() != "off" }
        return config
    }
}

struct SettingsView: View {
    @AppStorage(SettingsKeys.cdnMode) private var cdnMode: CDNMode = .mainlandMultiThread
    @AppStorage(SettingsKeys.customHost) private var customHost = ""
    @AppStorage(SettingsKeys.threadCount) private var threadCount = 0
    @AppStorage(SettingsKeys.bufferAhead) private var bufferAhead = 45.0
    @AppStorage(SettingsKeys.audioAcceleration) private var audioAcceleration = true
    @AppStorage(SettingsKeys.btrEnabled) private var btrEnabled = true

    /// BTR's choices; 0 = automatic.
    private let threadOptions = [0, 4, 8, 16, 32, 64, 128]
    private let bufferOptions: [Double] = [30, 45, 90, 180]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CycleRow(title: "CDN mode", selection: $cdnMode, options: CDNMode.allCases) { $0.label }
                    if cdnMode == .custom {
                        TextField("Custom CDN host (e.g. upos-sz-mirrorali.bilivideo.com)", text: $customHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("Network")
                } footer: {
                    Text("Press a row to switch to the next value. Mainland (BTR default): mainland CDN nodes, many parallel range requests. Overseas: overseas upos nodes plus the overseas URLs Bilibili returned.")
                }

                Section {
                    Toggle("BTR acceleration", isOn: $btrEnabled)
                } footer: {
                    Text("Off: plain pass-through like a normal player (one request per range to Bilibili's own address, no multi-connection download or prefetch). For comparing.")
                }

                Section("Downloader") {
                    CycleRow(title: "Threads per stream", selection: $threadCount, options: threadOptions) { $0 == 0 ? "Auto (8–64)" : "\($0)" }
                    CycleRow(title: "Buffer ahead", selection: $bufferAhead, options: bufferOptions) { "\(Int($0)) s" }
                    Toggle("Accelerate audio", isOn: $audioAcceleration)
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    LabeledContent("Services", value: ProcessInfo.processInfo.arguments.contains("-useMocks") ? "Mock" : "BiliKit + BTRCore")
                }
            }
            .navigationTitle("Settings")
        }
    }
}

/// One row that steps through its options on each press. Used instead of `Picker`, whose
/// pushed option list renders blank on tvOS 27 inside this TabView + NavigationStack.
struct CycleRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        Button {
            let i = options.firstIndex(of: selection) ?? -1
            selection = options[(i + 1) % options.count]
        } label: {
            LabeledContent(title, value: label(selection))
        }
    }
}
