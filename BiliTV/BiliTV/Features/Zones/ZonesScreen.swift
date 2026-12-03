import SwiftUI

/// 分区: the list of zones. Stub; the discover agent builds it.
struct ZonesScreen: View {
    var body: some View { PlaceholderScreen(title: "分区", name: "zones", systemImage: "square.grid.2x2") }
}

/// One zone's feed. Stub; the discover agent builds it.
struct ZoneScreen: View {
    let id: Int
    let name: String

    var body: some View { PlaceholderScreen(title: name.isEmpty ? "分区" : name, name: "zone", systemImage: "square.grid.2x2") }
}
