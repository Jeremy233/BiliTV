import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

@MainActor
final class LoginViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case showing(QRLoginTicket, QRPollStatus)
        case signedIn(BiliCredentials)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private var pollTask: Task<Void, Never>?

    /// Use the saved login (Keychain) if there is one; otherwise start the QR flow.
    func resume(auth: any AuthService) {
        pollTask?.cancel()
        phase = .loading
        pollTask = Task { [weak self] in
            if let creds = await auth.currentCredentials() {
                self?.phase = .signedIn(creds)
            } else if !Task.isCancelled {
                self?.start(auth: auth)
            }
        }
    }

    func signOut(auth: any AuthService) {
        pollTask?.cancel()
        Task { [weak self] in
            await auth.logout()
            self?.start(auth: auth)
        }
    }

    func start(auth: any AuthService) {
        pollTask?.cancel()
        phase = .loading
        pollTask = Task { [weak self] in
            do {
                let ticket = try await auth.createQRLogin()
                self?.phase = .showing(ticket, .waitingForScan)
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(2))
                    let status = try await auth.poll(key: ticket.key)
                    self?.phase = .showing(ticket, status)
                    if case .success(let creds) = status { self?.phase = .signedIn(creds); return }
                    if case .expired = status { return }
                }
            } catch is CancellationError {
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func stop() { pollTask?.cancel() }
}

struct LoginView: View {
    @Environment(\.services) private var services
    @StateObject private var model = LoginViewModel()

    var body: some View {
        HStack(alignment: .center, spacing: 80) {
            qrPanel
                .frame(width: 520, height: 520)
            VStack(alignment: .leading, spacing: 28) {
                if case .signedIn = model.phase {
                    Text("账号").font(.title2.bold())
                } else {
                    Text("登录哔哩哔哩").font(.title2.bold())
                    Text("打开手机上的哔哩哔哩 App，扫描左侧二维码。")
                        .foregroundStyle(.secondary)
                }
                statusLine
                if case .signedIn = model.phase {
                    Button("退出登录") { model.signOut(auth: services.auth) }
                } else {
                    Button("刷新二维码") { model.start(auth: services.auth) }
                }
            }
            .frame(maxWidth: 700, alignment: .leading)
        }
        .padding(80)
        .onAppear { if model.phase == .idle { model.resume(auth: services.auth) } }
        .onDisappear { model.stop() }
    }

    @ViewBuilder private var qrPanel: some View {
        switch model.phase {
        case .idle, .loading:
            ProgressView()
        case .failed:
            Image(systemName: "exclamationmark.triangle").font(.system(size: 120))
        case .signedIn:
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 200))
                .foregroundStyle(.green)
        case .showing(let ticket, let status):
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(.white)
                if let image = QRCode.image(for: ticket.url) {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(28)
                        .opacity(status == .expired ? 0.2 : 1)
                }
            }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch model.phase {
        case .idle, .loading:
            Label("正在获取二维码…", systemImage: "hourglass")
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon").foregroundStyle(.red)
        case .signedIn(let creds):
            Label("已登录：\(creds.displayName)。登录状态保存在这台 Apple TV 上。", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        case .showing(_, let status):
            switch status {
            case .waitingForScan:
                Label("等待扫码…", systemImage: "qrcode.viewfinder")
            case .scannedWaitingForConfirm:
                Label("已扫码，请在手机上确认", systemImage: "iphone")
                    .foregroundStyle(.orange)
            case .expired:
                Label("二维码已过期", systemImage: "clock.badge.xmark").foregroundStyle(.red)
            case .success(let creds):
                Label("已登录：\(creds.displayName)", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            }
        }
    }
}

enum QRCode {
    private static let context = CIContext()

    static func image(for string: String, moduleScale: CGFloat = 16) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?
            .transformed(by: CGAffineTransform(scaleX: moduleScale, y: moduleScale)) else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}
