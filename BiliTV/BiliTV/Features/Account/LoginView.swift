import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import BiliKit

/// The QR login: fetch a code, poll it every two seconds, and fetch a new one when it expires.
@MainActor @Observable
final class QRLoginModel {
    enum Phase: Equatable {
        case loading
        case waiting(QRLoginTicket)
        case scanned(QRLoginTicket)
        /// The code ran out; a new one is on its way.
        case expired(QRLoginTicket)
        case failed(String)
        case succeeded(BiliCredentials)

        var ticket: QRLoginTicket? {
            switch self {
            case .waiting(let t), .scanned(let t), .expired(let t): t
            default: nil
            }
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    private(set) var phase: Phase = .loading
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(_ auth: any AuthService) {
        task?.cancel()
        phase = .loading
        task = Task { [weak self] in await self?.run(auth) }
    }

    func stop() { task?.cancel() }

    private func run(_ auth: any AuthService) async {
        while !Task.isCancelled {
            let ticket: QRLoginTicket
            do {
                ticket = try await auth.createQRLogin()
            } catch {
                if !Task.isCancelled { phase = .failed(libraryLoadErrorText(error)) }
                return
            }
            phase = .waiting(ticket)
            guard await poll(ticket, auth) else { return }
            // Expired: say so for a moment, so the code changing under the user's phone is not a surprise.
            try? await Task.sleep(for: .seconds(1.2))
        }
    }

    /// Polls until the code is confirmed (false: stop) or expires (true: fetch a new one). A failed
    /// poll is retried; three in a row end the flow.
    private func poll(_ ticket: QRLoginTicket, _ auth: any AuthService) async -> Bool {
        var failures = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return false }
            do {
                switch try await auth.poll(key: ticket.key) {
                case .waitingForScan: phase = .waiting(ticket)
                case .scannedWaitingForConfirm: phase = .scanned(ticket)
                case .expired:
                    phase = .expired(ticket)
                    return true
                case .success(let credentials):
                    phase = .succeeded(credentials)
                    return false
                }
                failures = 0
            } catch {
                failures += 1
                if failures >= 3 {
                    phase = .failed(libraryLoadErrorText(error))
                    return false
                }
            }
        }
        return false
    }
}

// MARK: - The QR login

/// The code on the left; on the right the title, the three steps, what is happening now, and the
/// buttons (SPEC 6.16). Every change of state fades; nothing moves on its own.
struct LoginView: View {
    let model: QRLoginModel
    let onCancel: () -> Void

    private enum Focus: Hashable { case refresh, retry }

    @Environment(\.services) private var services
    /// Moves focus between 刷新二维码 and 重试; never read (see `FocusTracker`).
    @FocusState private var focus: Focus?

    var body: some View {
        HStack(alignment: .center, spacing: 120) {
            LoginQRCard(phase: model.phase)
            VStack(alignment: .leading, spacing: 0) {
                Text("扫码登录")
                    .font(Theme.Typography.heroTitle)
                    .foregroundStyle(Theme.Palette.primaryText)
                Text("登录后，历史记录、收藏和追番会与手机同步。")
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                LoginSteps(phase: model.phase)
                    .padding(.top, 64)
                LoginStatusLine(phase: model.phase)
                    .frame(minHeight: 96, alignment: .topLeading)
                    .padding(.top, 56)
                buttons
                    .padding(.top, 40)
            }
            .frame(width: 720, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .defaultFocus($focus, model.phase.isFailed ? .retry : .refresh)
        // The button that had focus changes when a failure turns 刷新二维码 into 重试 and back.
        .onChange(of: model.phase.isFailed) { _, failed in focus = failed ? .retry : .refresh }
    }

    private var buttons: some View {
        HStack(spacing: 24) {
            if model.phase.isFailed {
                Button("重试") { model.start(services.auth) }
                    .primaryAction()
                    .focused($focus, equals: .retry)
                    .accessibilityIdentifier("login.retry")
            } else {
                Button { model.start(services.auth) } label: { Label("刷新二维码", systemImage: "arrow.clockwise") }
                    .focused($focus, equals: .refresh)
                    .accessibilityIdentifier("login.refresh")
            }
            Button("取消", action: onCancel)
                .accessibilityIdentifier("login.cancel")
        }
        .font(Theme.Typography.button)
    }
}

// MARK: - QR card

/// The code on a white card, large enough to scan from the sofa. A code that was scanned or ran out
/// fades back behind a word saying so; the next code fades in over it.
struct LoginQRCard: View {
    let phase: QRLoginModel.Phase
    var size: CGFloat = 560

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: SettingsMetrics.panelRadius, style: .continuous).fill(.white)
            if let ticket = phase.ticket, let image = QRCode.image(for: ticket.url) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(44)
                    .opacity(isCovered ? 0.06 : 1)
                    .id(ticket.key)
                    .transition(.opacity)
            }
            if let note {
                VStack(spacing: 24) {
                    Image(systemName: note.systemImage)
                        .font(.system(size: 96, weight: .regular))
                        .foregroundStyle(SettingsMetrics.ink.opacity(note.isPlaceholder ? 0.12 : 0.88))
                    if let text = note.text {
                        Text(text)
                            .font(Theme.Typography.section)
                            .foregroundStyle(SettingsMetrics.ink)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .animation(Theme.Motion.fade, value: phase)
        .accessibilityElement()
        .accessibilityLabel("登录二维码")
        .accessibilityIdentifier("login.qr")
    }

    private var isCovered: Bool {
        switch phase {
        case .scanned, .expired: true
        default: false
        }
    }

    private struct Note: Equatable {
        let systemImage: String
        var text: String? = nil
        /// A still shape where the code will be, not a message.
        var isPlaceholder = false
    }

    private var note: Note? {
        switch phase {
        case .loading: Note(systemImage: "qrcode", isPlaceholder: true)
        case .scanned: Note(systemImage: "checkmark.circle", text: "已扫码")
        case .expired: Note(systemImage: "arrow.clockwise", text: "正在刷新")
        // The status line beside it says why.
        case .failed: Note(systemImage: "exclamationmark.triangle")
        case .waiting, .succeeded: nil
        }
    }
}

/// QR images from CoreImage, one point per module scaled up without smoothing.
enum QRCode {
    private static let context = CIContext()

    static func image(for string: String, moduleScale: CGFloat = 16) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        // M survives glare on a glossy screen and still keeps the modules large.
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?
            .transformed(by: CGAffineTransform(scaleX: moduleScale, y: moduleScale)) else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}

// MARK: - Steps and status

/// 打开手机哔哩哔哩 → 扫一扫 → 在手机上确认: the step the user is on is lit, the finished ones ticked.
struct LoginSteps: View {
    let phase: QRLoginModel.Phase

    private static let steps = ["打开手机上的哔哩哔哩", "用「扫一扫」扫描左边的二维码", "在手机上确认登录"]

    /// 0-based step the user is on; past the end when everything is done.
    private var current: Int {
        switch phase {
        case .loading, .waiting, .expired, .failed: 0
        case .scanned: 2
        case .succeeded: 3
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, text in
                // Opening the app and scanning are one act; both are lit until the phone has scanned.
                let isDone = index < current
                let isCurrent = !isDone && (index == current || (current == 0 && index == 1))
                HStack(spacing: 24) {
                    ZStack {
                        Circle().fill(isCurrent ? Color.white : Theme.Palette.surface)
                        if isDone {
                            Image(systemName: "checkmark").font(.callout.weight(.bold))
                        } else {
                            Text("\(index + 1)").font(Theme.Typography.button).monospacedDigit()
                        }
                    }
                    .foregroundStyle(isCurrent ? SettingsMetrics.ink : isDone ? Theme.Palette.primaryText : Theme.Palette.secondaryText)
                    .frame(width: 52, height: 52)
                    Text(text)
                        .font(.body)
                        .foregroundStyle(isCurrent ? Theme.Palette.primaryText : Theme.Palette.secondaryText)
                }
            }
        }
        .animation(Theme.Motion.snap, value: current)
    }
}

/// What is happening right now, in words that are true at every step.
struct LoginStatusLine: View {
    let phase: QRLoginModel.Phase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(text)
            } icon: {
                Image(systemName: systemImage)
            }
            .font(Theme.Typography.section)
            .foregroundStyle(Theme.Palette.primaryText)
            // Why it failed, with the code, on a line of its own so neither is cut off.
            if let detail {
                Text(detail)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
            }
        }
        .id(text)
        .transition(.opacity)
        .animation(Theme.Motion.fade, value: text)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("login.status")
    }

    private var text: String {
        switch phase {
        case .loading: "正在获取二维码…"
        case .waiting: "等待扫码"
        case .scanned: "已扫码，请在手机上确认"
        case .expired: "二维码已过期，正在刷新…"
        case .failed: "获取二维码失败"
        case .succeeded: "登录成功"
        }
    }

    private var systemImage: String {
        switch phase {
        case .loading, .waiting: "qrcode.viewfinder"
        case .scanned: "iphone"
        case .expired: "arrow.clockwise"
        case .failed: "exclamationmark.triangle"
        case .succeeded: "checkmark.circle"
        }
    }

    private var detail: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }
}

// MARK: - The account

/// Who is signed in: the avatar, the name and one information line (level, membership, coins), or
/// a note in its place. Settings shows it on the left of its first page; the login sheet shows it
/// centred when it greets the user and when it is opened while signed in.
struct LoginAccountBadge: View {
    let name: String
    let details: AccountProfile?
    var note: String? = nil
    /// Signed out: a figure in the empty circle.
    var isSignedOut = false
    var alignment: HorizontalAlignment = .center
    var avatarSize: CGFloat = 200

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            avatar
            Text(name)
                .font(Theme.Typography.heroTitle)
                .foregroundStyle(Theme.Palette.primaryText)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .lineLimit(2)
                .padding(.top, 40)
            if let line = detailLine {
                Text(line)
                    .font(Theme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .padding(.top, 14)
                    .transition(.opacity)
            }
            if let note {
                Text(note)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                    // A thought of its own after the information line, so further from it.
                    .padding(.top, detailLine == nil ? 18 : 36)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.fade, value: detailLine)
    }

    @ViewBuilder private var avatar: some View {
        if let face = details?.face {
            RemoteImage(url: URL(string: "\(face.absoluteString)@400w_400h_1c.webp"), maxPixel: Int(avatarSize * 2))
                .frame(width: avatarSize, height: avatarSize)
                .clipShape(.circle)
        } else {
            Circle()
                .fill(Theme.Palette.surface)
                .frame(width: avatarSize, height: avatarSize)
                .overlay {
                    // Signed in and loading, the bare circle the picture will fill.
                    if isSignedOut {
                        Image(systemName: "person.fill")
                            .font(.system(size: avatarSize * 0.4))
                            .foregroundStyle(Theme.Palette.tertiaryText)
                    }
                }
        }
    }

    /// "LV6 · 年度大会员 · 硬币 233.5".
    private var detailLine: String? {
        guard let details else { return nil }
        let membership = details.vipLabel ?? (details.isVIP ? "大会员" : nil)
        let coins = "硬币 \(details.coins.formatted(.number.precision(.fractionLength(0...1))))"
        return (["LV\(details.level)", membership, coins].compactMap { $0 }).joined(separator: " · ")
    }
}
