import SwiftUI
import BiliKit

/// The 弹幕 / 弹幕屏蔽 sections of 设置 (same options as the player's 弹幕 menu, plus the block lists).
struct DanmakuSettingsSections: View {
    @Environment(\.services) private var services
    @State private var s = DanmakuSettings.load()
    @State private var accountRules = DanmakuAccountRules.load()
    @State private var syncedAt = DanmakuAccountRules.syncedAt
    @State private var syncing = false
    @State private var syncMessage: String?
    @State private var newKeyword = ""
    @State private var newUser = ""
    @State private var pendingDelete: PendingDelete?

    private struct PendingDelete: Identifiable {
        enum Kind { case keyword, user }
        let kind: Kind
        let value: String
        var id: String { "\(kind)-\(value)" }
    }

    var body: some View {
        Group {
            Section {
                SwitchRow(title: "弹幕", isOn: $s.enabled)
                CycleRow(title: "不透明度", selection: $s.opacity, options: DanmakuSettings.opacityOptions, label: DanmakuSettings.percent)
                CycleRow(title: "显示区域", selection: $s.area, options: DanmakuSettings.Area.allCases) { $0.label }
                SwitchRow(title: "防重叠", isOn: $s.preventOverlap)
                CycleRow(title: "字体大小", selection: $s.fontScale, options: DanmakuSettings.fontScaleOptions, label: DanmakuSettings.percent)
                CycleRow(title: "弹幕速度", selection: $s.scrollDuration, options: DanmakuSettings.speedOptions, label: DanmakuSettings.speedLabel)
                CycleRow(title: "同屏数量", selection: $s.maxOnScreen, options: DanmakuSettings.maxOnScreenOptions, label: DanmakuSettings.countLabel)
                SwitchRow(title: "粗体", isOn: $s.bold)
                CycleRow(title: "描边类型", selection: $s.outline, options: DanmakuSettings.Outline.allCases) { $0.label }
                Button("恢复默认") { s = s.resetToDefaults() }
            } header: {
                Text("弹幕")
            } footer: {
                Text("播放中按遥控器显示进度条，在「弹幕」菜单里也能开关弹幕、调整这些设置，立即生效。恢复默认不会清空屏蔽列表。")
            }

            Section {
                ForEach(DanmakuSettings.BlockType.allCases) { t in
                    SwitchRow(title: "屏蔽\(t.label)弹幕", isOn: Binding(get: { s.isBlocked(t) }, set: { s.setBlocked(t, $0) }))
                }
                CycleRow(title: "智能云屏蔽", selection: $s.cloudLevel, options: DanmakuSettings.cloudLevelOptions, label: DanmakuSettings.cloudLabel)
            } header: {
                Text("屏蔽类型")
            } footer: {
                Text("彩色：只显示白色弹幕。高级：定位 / 移动的特殊弹幕。智能云屏蔽：等级越高，屏蔽的低质量弹幕越多。")
            }

            Section {
                SwitchRow(title: "使用账号的屏蔽列表", isOn: $s.syncAccount)
                if s.syncAccount {
                    Button { Task { await syncNow() } } label: {
                        LabeledContent("立即同步", value: syncing ? "同步中…" : (syncMessage ?? accountSummary))
                    }
                    .disabled(syncing)
                }
                TextField("添加屏蔽词（/正则/ 也可以）", text: $newKeyword)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(addKeyword)
                ForEach(s.keywords, id: \.self) { k in
                    Button { pendingDelete = PendingDelete(kind: .keyword, value: k) } label: {
                        LabeledContent(k, value: k.hasPrefix("/") && k.hasSuffix("/") && k.count > 2 ? "正则" : "关键词")
                    }
                }
                TextField("添加屏蔽用户（UID）", text: $newUser)
                    .keyboardType(.numberPad)
                    .onSubmit(addUser)
                ForEach(s.blockedUsers, id: \.self) { u in
                    Button { pendingDelete = PendingDelete(kind: .user, value: u) } label: {
                        LabeledContent("UID \(u)", value: "用户")
                    }
                }
            } header: {
                Text("关键词 / 用户屏蔽")
            } footer: {
                Text("账号的屏蔽列表（网页播放器「弹幕屏蔽设定」）在每次播放时自动同步，只读。在这里添加的只保存在这台 Apple TV 上；按一下条目可删除。")
            }
        }
        .onAppear {
            // The player's 弹幕 menu may have changed things since this tab was built.
            s = DanmakuSettings.load()
            accountRules = DanmakuAccountRules.load()
            syncedAt = DanmakuAccountRules.syncedAt
        }
        .onChange(of: s) { _, new in new.save() }
        .confirmationDialog(pendingDelete.map { "删除「\($0.kind == .user ? "UID " + $0.value : $0.value)」？" } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { p in
            Button("删除", role: .destructive) {
                switch p.kind {
                case .keyword: s.keywords.removeAll { $0 == p.value }
                case .user: s.blockedUsers.removeAll { $0 == p.value }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var accountSummary: String {
        let when = syncedAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "未同步"
        return "\(DanmakuAccountRules.summary(accountRules)) · \(when)"
    }

    private func syncNow() async {
        syncing = true
        defer { syncing = false }
        if let rules = await DanmakuAccountRules.sync(using: services.danmaku) {
            accountRules = rules
            syncedAt = DanmakuAccountRules.syncedAt
            syncMessage = nil
        } else {
            syncMessage = "同步失败（需要登录）"
        }
    }

    private func addKeyword() {
        let k = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        newKeyword = ""
        guard !k.isEmpty, !s.keywords.contains(k) else { return }
        s.keywords.append(k)
    }

    private func addUser() {
        let u = newUser.trimmingCharacters(in: .whitespacesAndNewlines)
        newUser = ""
        guard let mid = Int(u), mid > 0, !s.blockedUsers.contains(String(mid)) else { return }
        s.blockedUsers.append(String(mid))
    }
}
