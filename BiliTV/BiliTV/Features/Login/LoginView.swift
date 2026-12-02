import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

@MainActor
final class LoginViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case showing(QRLoginTicket, QRPollStatus)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private var pollTask: Task<Void, Never>?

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
                    if case .success = status { return }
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
                Text("Sign in to Bilibili")
                    .font(.title2.bold())
                Text("Open the Bilibili app on your phone and scan the code.")
                    .foregroundStyle(.secondary)
                statusLine
                Button("Refresh QR code") { model.start(auth: services.auth) }
            }
            .frame(maxWidth: 700, alignment: .leading)
        }
        .padding(80)
        .onAppear { if model.phase == .idle { model.start(auth: services.auth) } }
        .onDisappear { model.stop() }
    }

    @ViewBuilder private var qrPanel: some View {
        switch model.phase {
        case .idle, .loading:
            ProgressView()
        case .failed:
            Image(systemName: "exclamationmark.triangle").font(.system(size: 120))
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
            Label("Requesting QR code…", systemImage: "hourglass")
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon").foregroundStyle(.red)
        case .showing(_, let status):
            switch status {
            case .waitingForScan:
                Label("Waiting for scan…", systemImage: "qrcode.viewfinder")
            case .scannedWaitingForConfirm:
                Label("Scanned — confirm on your phone", systemImage: "iphone")
                    .foregroundStyle(.orange)
            case .expired:
                Label("QR code expired", systemImage: "clock.badge.xmark").foregroundStyle(.red)
            case .success(let creds):
                Label("Signed in as \(creds.displayName) (mid \(creds.mid))", systemImage: "checkmark.seal.fill")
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
