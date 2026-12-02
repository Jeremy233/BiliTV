import SwiftUI

struct PlayRequest: Identifiable, Equatable {
    let id = UUID()
    let bvid: String
    let quality: VideoQuality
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
                    Picker("Quality", selection: $quality) {
                        ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
                    }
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
    }

    private func play(_ raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        recentRaw = ([id] + recent.filter { $0 != id }).prefix(10).joined(separator: ",")
        request = PlayRequest(bvid: id, quality: quality)
    }
}
