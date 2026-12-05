import SwiftUI
import Observation

/// Short confirmations: "已加入稍后再看". One at a time, top centre, gone after a moment.
///
///     ToastCenter.shared.show("已加入稍后再看")
///     ToastCenter.shared.show("网络不给力", systemImage: "exclamationmark.triangle")
@MainActor @Observable
final class ToastCenter {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let systemImage: String
    }

    static let shared = ToastCenter()

    private(set) var current: Toast?
    @ObservationIgnored private var dismissal: Task<Void, Never>?

    func show(_ text: String, systemImage: String = "checkmark") {
        dismissal?.cancel()
        withAnimation(Theme.Motion.spring) { current = Toast(text: text, systemImage: systemImage) }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2300))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.quick) { self?.current = nil }
        }
    }
}

/// Draws the current toast. Installed once by `RootView`; presented covers install their own.
struct ToastOverlay: View {
    private let center = ToastCenter.shared

    var body: some View {
        VStack {
            if let toast = center.current {
                Label(toast.text, systemImage: toast.systemImage)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 30)
                    .frame(height: 66)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityIdentifier("toast")
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        // Top of the safe area (60pt from the screen edge).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}
