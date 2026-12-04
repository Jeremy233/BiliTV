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

/// The code on the left; the steps, the status and the buttons on the right (SPEC 6.16).
struct LoginView: View {
    let model: QRLoginModel
    let onCancel: () -> Void

    @Environment(\.services) private var services

    var body: some View {
        HStack(alignment: .center, spacing: 110) {
            LoginQRCard(phase: model.phase)
            VStack(alignment: .leading, spacing: 0) {
                Text("扫码登录").font(.title2.weight(.semibold))
                Text("登录后，观看历史和收藏会与手机同步。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(.top, 14)
                LoginSteps(phase: model.phase)
                    .padding(.top, 60)
                LoginStatusLine(phase: model.phase)
                    .frame(minHeight: 60, alignment: .topLeading)
                    .padding(.top, 52)
                HStack(spacing: 24) {
                    if case .failed = model.phase {
                        Button("重试") { model.start(services.auth) }
                            .primaryAction()
                            .accessibilityIdentifier("login.retry")
                    } else {
                        Button { model.start(services.auth) } label: { Label("刷新二维码", systemImage: "arrow.clockwise") }
                            .accessibilityIdentifier("login.refresh")
                    }
                    Button("取消", action: onCancel)
                        .accessibilityIdentifier("login.cancel")
                }
                .padding(.top, 52)
            }
            .frame(width: 700, alignment: .leading)
        }
    }
}

// MARK: - QR card

/// The code on a white card, large enough to scan from the sofa. Scanned and expired codes blur
/// behind a note saying so.
struct LoginQRCard: View {
    let phase: QRLoginModel.Phase
    var size: CGFloat = 600

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 44, style: .continuous).fill(.white)
            if let ticket = phase.ticket, let image = QRCode.image(for: ticket.url) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(44)
                    .blur(radius: covered ? 14 : 0)
                    .opacity(covered ? 0.18 : 1)
                    .id(ticket.key)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            overlay
                .foregroundStyle(Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255))
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
        .frame(width: size, height: size)
        .compositingGroup()
        .shadow(color: .white.opacity(0.12), radius: 60)
        .animation(Theme.Motion.spring, value: phase)
        .accessibilityElement()
        .accessibilityLabel("登录二维码")
        .accessibilityIdentifier("login.qr")
    }

    private var covered: Bool {
        switch phase {
        case .scanned, .expired: true
        default: false
        }
    }

    @ViewBuilder private var overlay: some View {
        switch phase {
        case .loading:
            ProgressView().tint(.black).scaleEffect(1.4)
        case .scanned:
            note("已扫码", systemImage: "iphone.gen3.radiowaves.left.and.right")
        case .expired:
            // Turned by the clock, not by a repeat-forever animation (see ARCHITECTURE "Focus").
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                note("二维码已过期", systemImage: "arrow.clockwise",
                     angle: reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) * 300)
            }
        case .failed:
            note("二维码获取失败", systemImage: "exclamationmark.triangle")
        case .waiting, .succeeded:
            EmptyView()
        }
    }

    private func note(_ text: String, systemImage: String, angle: Double = 0) -> some View {
        VStack(spacing: 26) {
            Image(systemName: systemImage)
                .font(.system(size: 120, weight: .regular))
                .rotationEffect(.degrees(angle))
            Text(text).font(.title3.weight(.semibold))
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

/// 打开手机哔哩哔哩 → 扫一扫 → 在手机上确认, the current step lit and the finished ones ticked.
struct LoginSteps: View {
    let phase: QRLoginModel.Phase

    private static let steps = ["打开手机上的哔哩哔哩", "用「扫一扫」对准左边的二维码", "在手机上确认登录"]

    /// 0-based step the user is on; past the end when everything is done.
    private var current: Int {
        switch phase {
        case .loading, .waiting, .expired, .failed: 0
        case .scanned: 2
        case .succeeded: 3
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, text in
                // Opening the app and scanning are one act; both are lit until the phone has scanned.
                let isDone = index < current
                let isCurrent = !isDone && (index == current || (current == 0 && index == 1))
                HStack(spacing: 22) {
                    ZStack {
                        Circle().fill(isCurrent ? Color.white : Color.white.opacity(isDone ? 0.24 : 0.1))
                        if isDone {
                            Image(systemName: "checkmark").font(.callout.weight(.bold))
                        } else {
                            Text("\(index + 1)").font(.callout.weight(.semibold)).monospacedDigit()
                        }
                    }
                    .foregroundStyle(isCurrent ? Color.black : Color.white)
                    .frame(width: 52, height: 52)
                    Text(text)
                        .font(.body)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                }
            }
        }
        .animation(Theme.Motion.spring, value: current)
    }
}

/// What is happening right now, in words that are true at every step.
struct LoginStatusLine: View {
    let phase: QRLoginModel.Phase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                indicator.frame(width: 40)
                Text(text).font(.headline)
            }
            // Why it failed, with the code, on a line of its own so neither is cut off.
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.leading, 58)
            }
        }
        .foregroundStyle(isProblem ? Color.white.opacity(0.64) : .white)
        .id(text)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 16)), removal: .opacity))
        .animation(Theme.Motion.spring, value: text)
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

    private var detail: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    private var isProblem: Bool {
        if case .failed = phase { return true }
        return false
    }

    @ViewBuilder private var indicator: some View {
        switch phase {
        case .waiting:
            // A slow breath, driven by the clock.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .opacity(reduceMotion ? 1 : 0.55 + 0.45 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 1.1))
            }
        case .scanned: Image(systemName: "iphone.gen3").font(.headline)
        case .expired, .loading: Image(systemName: "arrow.clockwise").font(.headline)
        case .failed: Image(systemName: "exclamationmark.triangle").font(.headline)
        case .succeeded: Image(systemName: "checkmark.circle.fill").font(.headline)
        }
    }
}

// MARK: - Signed in

/// Who is signed in: avatar, a title (the name, or a greeting), level and membership.
struct LoginAccountBadge: View {
    let title: String
    let details: AccountProfile?
    var avatarSize: CGFloat = 200

    /// The avatar's own colour, for the light under it.
    @State private var tint: Color?

    var body: some View {
        VStack(spacing: 28) {
            RemoteImage(url: details?.face.flatMap { URL(string: "\($0.absoluteString)@400w_400h_1c.webp") },
                        maxPixel: Int(avatarSize * 2)) { tint = $0.tint }
                .frame(width: avatarSize, height: avatarSize)
                .clipShape(.circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.24), lineWidth: 2) }
                .background { FocusGlow(tint: tint, isOn: true, cornerRadius: avatarSize / 2) }
            VStack(spacing: 10) {
                Text(title).font(.title2.weight(.semibold)).lineLimit(1)
                if let line = detailLine {
                    Text(line).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    /// "LV6 · 年度大会员".
    private var detailLine: String? {
        guard let details else { return nil }
        return (["LV\(details.level)"] + [details.vipLabel].compactMap { $0 }).joined(separator: " · ")
    }
}
