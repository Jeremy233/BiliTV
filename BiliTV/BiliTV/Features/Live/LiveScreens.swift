import SwiftUI

// Stubs. The live agent builds these and may split them into more files.

/// 直播: followed streamers who are live, recommendations and areas.
struct LiveScreen: View {
    var body: some View { PlaceholderScreen(title: "直播", name: "live", systemImage: "dot.radiowaves.left.and.right") }
}

/// The rooms of one live area.
struct LiveAreaScreen: View {
    let parentID: Int
    let areaID: Int
    let name: String

    var body: some View { PlaceholderScreen(title: name.isEmpty ? "直播分区" : name, name: "liveArea", systemImage: "dot.radiowaves.left.and.right") }
}

/// A live room, full screen. `PlayerHost` presents it for `PlayRequest.Kind.live`.
struct LiveRoomScreen: View {
    let roomID: Int

    var body: some View {
        PlaceholderScreen(title: "直播间 \(roomID)", name: nil, systemImage: "dot.radiowaves.left.and.right", note: "直播播放正在接入。按返回键关闭。")
    }
}
