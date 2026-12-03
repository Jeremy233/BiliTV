import SwiftUI

/// 设置 › 关于 › 调试播放: play any BV id, with the recent ones kept. Quality comes from the
/// player's own 画质 menu. The launch arguments `-autoplay BVxxxx [-qn 126] [-page 2]` and
/// `-probe BVxxxx` are handled by `RootView`.
struct DebugPlayView: View {
    @AppStorage("debug.bvid") private var bvid = "BV19u8BzREBk"
    @AppStorage("debug.recent") private var recentRaw = "BV19u8BzREBk"
    @Environment(PlayerCoordinator.self) private var player

    private var recent: [String] {
        recentRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        Form {
            Section("视频") {
                TextField("BV 号", text: $bvid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    play(bvid)
                } label: {
                    Label("播放", systemImage: "play.fill")
                }
                .disabled(bvid.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !recent.isEmpty {
                Section("最近") {
                    ForEach(recent, id: \.self) { id in
                        Button(id) { bvid = id; play(id) }
                    }
                }
            }
        }
        .navigationTitle("调试播放")
    }

    private func play(_ raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        recentRaw = ([id] + recent.filter { $0 != id }).prefix(10).joined(separator: ",")
        player.play(PlayRequest(kind: .video(bvid: id, page: nil)))
    }
}
