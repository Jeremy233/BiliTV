import SwiftUI

enum SettingsKeys {
    static let cdnMode = "settings.cdnMode"
    static let customHost = "settings.customHost"
    static let threadCount = "settings.threadCount"
    static let bufferAhead = "settings.bufferAheadSeconds"
    static let audioAcceleration = "settings.audioAcceleration"

    static func proxyConfiguration(_ defaults: UserDefaults = .standard) -> ProxyConfiguration {
        var config = ProxyConfiguration()
        if let raw = defaults.string(forKey: cdnMode), let mode = CDNMode(rawValue: raw) { config.cdnMode = mode }
        config.customHost = defaults.string(forKey: customHost) ?? ""
        config.threadCount = defaults.integer(forKey: threadCount)   // 0 / unset = auto
        let ahead = defaults.double(forKey: bufferAhead)
        if ahead > 0 { config.bufferAheadSeconds = ahead }
        if defaults.object(forKey: audioAcceleration) != nil { config.audioAcceleration = defaults.bool(forKey: audioAcceleration) }
        return config
    }
}

struct SettingsView: View {
    @AppStorage(SettingsKeys.cdnMode) private var cdnMode: CDNMode = .mainlandMultiThread
    @AppStorage(SettingsKeys.customHost) private var customHost = ""
    @AppStorage(SettingsKeys.threadCount) private var threadCount = 0
    @AppStorage(SettingsKeys.bufferAhead) private var bufferAhead = 45.0
    @AppStorage(SettingsKeys.audioAcceleration) private var audioAcceleration = true

    /// BTR's choices; 0 = automatic.
    private let threadOptions = [0, 4, 8, 16, 32, 64, 128]
    private let bufferOptions: [Double] = [30, 45, 90, 180]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("CDN mode", selection: $cdnMode) {
                        ForEach(CDNMode.allCases) { Text($0.label).tag($0) }
                    }
                    if cdnMode == .custom {
                        TextField("Custom CDN host (e.g. upos-sz-mirrorali.bilivideo.com)", text: $customHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("Network")
                } footer: {
                    Text("Mainland multi-thread: keep the mainland CDN URL and download each segment over many parallel range requests (BTR-style). Overseas: rewrite to an overseas upos host.")
                }

                Section("Downloader") {
                    Picker("Threads per stream", selection: $threadCount) {
                        ForEach(threadOptions, id: \.self) { Text($0 == 0 ? "Auto (8–64)" : "\($0)").tag($0) }
                    }
                    Picker("Buffer ahead", selection: $bufferAhead) {
                        ForEach(bufferOptions, id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }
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
