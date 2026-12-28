import SwiftUI
import MantleCore
import MantleSystem

/// Speed test and Eject All. Lives on its own so the System page only redraws for it.
@MainActor
final class NetworkToolsModel: ObservableObject {
    enum SpeedState: Equatable {
        case idle
        case running(started: Date)
        case done(SpeedTestResult)
        case failed(String)
    }

    @Published private(set) var speed: SpeedState = .idle
    @Published private(set) var ejecting = false
    /// The last finished result, kept while a new test runs.
    @Published private(set) var lastResult: SpeedTestResult?

    private let runner = SpeedTestRunner()
    private var task: Task<Void, Never>?

    var isTesting: Bool { if case .running = speed { return true } else { return false } }

    func startSpeedTest() {
        guard !isTesting else { return }
        speed = .running(started: Date())
        let runner = self.runner
        task = Task { [weak self] in
            do {
                let result = try await runner.run()
                guard let self else { return }
                self.speed = .done(result)
                self.lastResult = result
                AppModel.shared.showToast("↓ \(SpeedTestResult.format(bitsPerSecond: result.download))  ↑ \(SpeedTestResult.format(bitsPerSecond: result.upload))",
                                          detail: "Speed test finished", symbol: "speedometer", page: .system)
            } catch SpeedTestError.cancelled {
                self?.speed = self?.lastResult.map { .done($0) } ?? .idle
            } catch {
                self?.speed = .failed(String(describing: error))
            }
        }
    }

    func cancelSpeedTest() {
        runner.cancel()
    }

    func ejectAll() {
        guard !ejecting else { return }
        ejecting = true
        Task.detached(priority: .userInitiated) {
            let outcome = DiskEjector.ejectAll()
            await MainActor.run {
                self.ejecting = false
                let s = EjectPlanner.summary(ejected: outcome.ejected, failed: outcome.failed)
                AppModel.shared.showToast(s.title, detail: s.detail, symbol: "eject.fill",
                                          warning: !outcome.failed.isEmpty)
            }
        }
    }
}

/// The speed test block inside the System page's Network card.
struct SpeedTestSection: View {
    @ObservedObject var net: NetworkToolsModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.5)
            switch net.speed {
            case .idle:
                HStack {
                    Text("Speed test").foregroundStyle(QuietText())
                    Spacer()
                    Button("Run") { net.startSpeedTest() }
                }
            case .running(let started):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: started, by: 1)) { ctx in
                        Text("Testing… \(Int(ctx.date.timeIntervalSince(started)))s")
                            .monospacedDigit().foregroundStyle(QuietText())
                    }
                    Spacer()
                    Button("Stop") { net.cancelSpeedTest() }
                }
            case .done(let r):
                results(r)
            case .failed(let why):
                HStack {
                    Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(2)
                    Spacer()
                    Button("Retry") { net.startSpeedTest() }
                }
            }
        }
        .font(theme.font(0.88))
        .buttonStyle(.borderless)
    }

    private func results(_ r: SpeedTestResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                Label(SpeedTestResult.format(bitsPerSecond: r.download), systemImage: "arrow.down.circle.fill")
                Label(SpeedTestResult.format(bitsPerSecond: r.upload), systemImage: "arrow.up.circle.fill")
                Spacer()
                Button("Again") { net.startSpeedTest() }
            }
            .font(theme.font(0.95, weight: .semibold))
            .monospacedDigit()
            HStack(spacing: 10) {
                if let rating = r.responsivenessRating, let rpm = r.responsiveness {
                    Text("Responsiveness: \(rating) (\(Int(rpm)) RPM)")
                }
                if let ms = r.idleLatency { Text("Ping \(Int(ms.rounded())) ms") }
            }
            .font(theme.font(0.75)).foregroundStyle(QuietText())
            Text("Tested \(r.date, style: .relative) ago with Apple's servers")
                .font(theme.font(0.7)).foregroundStyle(.tertiary)
        }
    }
}

/// The live caption under the Speed test and Eject disks tiles.
struct NetTileLabel: View {
    enum Kind { case speed, eject }
    @ObservedObject var net: NetworkToolsModel
    let kind: Kind
    @Environment(\.theme) private var theme

    var body: some View {
        Text(caption).font(theme.font(0.8)).lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
    }

    private var caption: String {
        switch kind {
        case .eject: return net.ejecting ? "Ejecting…" : "Eject disks"
        case .speed:
            if net.isTesting { return "Testing…" }
            if let r = net.lastResult { return "↓ " + SpeedTestResult.format(bitsPerSecond: r.download) }
            return "Speed test"
        }
    }
}
