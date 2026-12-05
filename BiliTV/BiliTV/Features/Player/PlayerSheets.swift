import SwiftUI
import BiliKit

/// A sheet in the middle of the screen over a dimmed background: the folder picker, the share
/// code. Solid, not glass: it can open over the player's glass panel (SPEC 2).
private struct PlayerSheet<Content: View>: View {
    var width: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            content()
                .padding(60)
                .frame(width: width, alignment: .leading)
                .background(PlayerPanelPalette.sheet, in: .rect(cornerRadius: PlayerPanelMetrics.radius, style: .continuous))
        }
        .presentationBackground(.clear)
    }
}

/// Pick the folders this video should be in. Also opened by the long-press menu of any video.
struct FavFolderSheet: View {
    let aid: Int
    let onDone: (Bool) -> Void

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [FavFolder]?
    @State private var selected = Set<Int>()
    @State private var original = Set<Int>()
    @State private var message: String?
    @State private var saving = false

    var body: some View {
        PlayerSheet(width: 940) {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("收藏到")
                        .font(Theme.Typography.section)
                        .foregroundStyle(Theme.Palette.primaryText)
                    Text("可以选多个收藏夹")
                        .font(.body)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Group {
                    if let folders {
                        let list = VStack(spacing: 4) {
                            ForEach(folders) { folder in folderRow(folder) }
                        }
                        // Up to six rows as they are; more scroll.
                        if folders.count <= 6 {
                            list
                        } else {
                            ScrollView { list.padding(.vertical, 8) }.scrollClipDisabled().frame(height: 560)
                        }
                    } else if message == nil {
                        FolderSkeleton()
                    }
                }
                .focusSection()
                if let message {
                    Text(message)
                        .font(.body)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                HStack(spacing: 24) {
                    Button(saving ? "正在保存" : "完成") { save() }
                        .primaryAction()
                        .disabled(folders == nil || saving)
                        .accessibilityIdentifier("favorite.done")
                    Button("取消") { dismiss() }
                }
                .focusSection()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("favorite.sheet")
        .task { await load() }
    }

    /// A folder: ticked while the video is in it. Select ticks or unticks; 完成 saves.
    private func folderRow(_ folder: FavFolder) -> some View {
        let isOn = selected.contains(folder.id)
        return Button {
            if isOn { selected.remove(folder.id) } else { selected.insert(folder.id) }
        } label: {
            HStack(spacing: 24) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Theme.Palette.primaryText : Theme.Palette.tertiaryText)
                Text(folder.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(1)
                Spacer()
                Text("\(folder.mediaCount) 个内容")
                    .font(Theme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            .padding(.horizontal, 24)
            .frame(height: 84)
        }
        .buttonStyle(PlayerPanelCardStyle(cornerRadius: 22, focusedScale: 1.015))
        // The ticks line up with the title above; the fill reaches out past them when focused.
        .padding(.horizontal, -24)
        .accessibilityIdentifier("favorite.folder.\(folder.id)")
    }

    private func load() async {
        do {
            let list = try await services.interact.favFolders(aid: aid)
            original = Set(list.filter { $0.favState == 1 }.map(\.id))
            selected = original
            folders = list
            if list.isEmpty { message = "还没有收藏夹。在手机上新建一个后再来收藏。" }
        } catch { message = actionErrorText(error) }
    }

    private func save() {
        let add = Array(selected.subtracting(original)), remove = Array(original.subtracting(selected))
        guard !add.isEmpty || !remove.isEmpty else { dismiss(); return }
        saving = true
        Task {
            do {
                try await services.interact.setFavourite(aid: aid, add: add, remove: remove)
                onDone(!selected.isEmpty)
                dismiss()
            } catch {
                message = actionErrorText(error)
                saving = false
            }
        }
    }

    /// Still rows in the shape of folders while they load.
    private struct FolderSkeleton: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 24) {
                        Circle().fill(Theme.Palette.placeholder).frame(width: 40, height: 40)
                        RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.placeholder).frame(width: 320, height: 30)
                    }
                    .frame(height: 84)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// tvOS has no clipboard, so "分享" shows the video's b23.tv short link as a QR code: scanned with
/// a phone it opens the video in the Bilibili app.
struct ShareSheet: View {
    let title: String
    let url: String

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var link: String?

    var body: some View {
        PlayerSheet {
            HStack(alignment: .center, spacing: 64) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white)
                    if let image = QRCode.image(for: link ?? url) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().padding(28)
                    }
                }
                .frame(width: 420, height: 420)
                VStack(alignment: .leading, spacing: 20) {
                    Text("用手机扫码打开")
                        .font(Theme.Typography.section)
                        .foregroundStyle(Theme.Palette.primaryText)
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.Palette.primaryText)
                        .lineLimit(3)
                    Text("扫码后在哔哩哔哩 App 里打开，可以在手机上分享给朋友。")
                        .font(.body)
                        .foregroundStyle(Theme.Palette.secondaryText)
                    Text(link ?? url)
                        .font(Theme.Typography.meta.monospaced())
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(2)
                    Button("完成") { dismiss() }
                        .padding(.top, 16)
                        .accessibilityIdentifier("share.done")
                }
                .frame(width: 640, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("share.sheet")
        .task { link = try? await services.interact.shortLink(url) }
    }
}
