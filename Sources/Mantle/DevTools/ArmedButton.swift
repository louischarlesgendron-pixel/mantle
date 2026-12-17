import SwiftUI

/// A destructive button that needs two clicks: the first turns it into a red "Stop" / "Delete
/// 3.7 GB" capsule, the second does it. It disarms by itself after a few seconds, and a
/// double-click can't fire it (the second click has to come a moment later). Used instead of a
/// dialog, which draws its dimmed backdrop outside the rounded panel.
struct ArmedButton: View {
    @Environment(\.theme) private var theme
    var symbol: String? = nil
    var title: String? = nil
    var confirmTitle: String
    var help: String
    var disabled = false
    var action: () -> Void

    @State private var armedAt: Date?
    @State private var disarm: Task<Void, Never>?

    private var armed: Bool { armedAt != nil }

    var body: some View {
        Button {
            if let at = armedAt {
                guard Date().timeIntervalSince(at) > 0.35 else { return }
                disarm?.cancel()
                withAnimation(.snappy(duration: 0.2)) { armedAt = nil }
                action()
            } else {
                withAnimation(.snappy(duration: 0.2)) { armedAt = Date() }
                disarm?.cancel()
                disarm = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if !Task.isCancelled { withAnimation(.snappy(duration: 0.2)) { armedAt = nil } }
                }
            }
        } label: {
            label
                .foregroundStyle(armed ? Color.white : (symbol != nil && title == nil ? Color.red : Color.primary))
                .frame(height: 26)
                .padding(.horizontal, armed || title != nil ? 10 : 0)
                .frame(minWidth: 26)
                .background(Capsule().fill(armed ? Color.red : (symbol != nil && title == nil ? Color.red.opacity(0.12) : Color.primary.opacity(0.12))))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .help(armed ? "Click again to confirm" : help)
        .onDisappear { disarm?.cancel() }
    }

    @ViewBuilder
    private var label: some View {
        if armed {
            Text(confirmTitle).font(theme.font(0.78, weight: .semibold)).lineLimit(1).fixedSize()
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
        } else if let title {
            Text(title).font(theme.font(0.78, weight: .semibold)).lineLimit(1).fixedSize()
        } else if let symbol {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
        }
    }
}
