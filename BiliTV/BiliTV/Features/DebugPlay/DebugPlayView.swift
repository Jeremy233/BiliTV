import SwiftUI

struct PlayRequest: Identifiable, Equatable {
    let id = UUID()
    let bvid: String
    let quality: VideoQuality
    /// 1-based part.
    var page: Int = 1
    /// Resume position in seconds (from watch history).
    var startPosition: Double? = nil
}

struct DebugPlayView: View {
    @AppStorage("debug.bvid") private var bvid = "BV19u8BzREBk"
    @AppStorage("debug.recent") private var recentRaw = "BV19u8BzREBk"
    @AppStorage("debug.quality") private var quality: VideoQuality = .dolbyVision
    @State private var request: PlayRequest?

    private var recent: [String] {
        recentRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Video") {
                    TextField("BV id", text: $bvid)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    CycleRow(title: "Quality", selection: $quality, options: VideoQuality.allCases) { $0.label }
                    Button {
                        play(bvid)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .disabled(bvid.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if !recent.isEmpty {
                    Section("Recent") {
                        ForEach(recent, id: \.self) { id in
                            Button(id) { bvid = id; play(id) }
                        }
                    }
                }
            }
            .navigationTitle("Debug Play")
        }
        .fullScreenCover(item: $request) { req in
            PlayerScreen(request: req)
        }
        .task { autoStart() }
    }

    /// Debug launch arguments: `-autoplay BVxxxx [-qn 126] [-page 2] [-seek s] [-panel info|list]` opens the player at once;
    /// `-probe BVxxxx [-qn 126]` runs the CDN bandwidth probe (console only).
    private func autoStart() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        func value(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let qn = value("-qn").flatMap(Int.init) ?? VideoQuality.dolbyVision.rawValue
        if let bv = value("-probe") {
            Task.detached { await NetProbe.run(bvid: bv, qn: qn, client: RealServices.client) }
        } else if let bv = value("-autoplay"), request == nil {
            request = PlayRequest(bvid: bv, quality: VideoQuality(rawValue: qn) ?? .dolbyVision,
                                  page: value("-page").flatMap(Int.init) ?? 1,
                                  startPosition: value("-seek").flatMap(Double.init))
        }
        #endif
    }

    private func play(_ raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        recentRaw = ([id] + recent.filter { $0 != id }).prefix(10).joined(separator: ",")
        request = PlayRequest(bvid: id, quality: quality)
    }
}
