import SwiftUI
import Combine
import MantleCore
import MantleSystem

/// The numbers that change every second. They live apart from `AppModel`, so a new reading
/// redraws only the readouts that show it (see `Live`), not the whole panel, its glass and
/// the menu bar icon. Read them through the model (`model.cpu`), from a view that observes
/// this object or inside `Live { }`; anywhere else they won't refresh on their own.
@MainActor
final class LiveStats: ObservableObject {
    @Published var cpu: CPUUsage = .zero
    @Published var cpuHistory = RingBuffer<Double>(capacity: 60)
    @Published var memory: MemoryStats?
    @Published var disk: DiskStats?
    @Published var network: NetworkRate = .zero
    @Published var networkInHistory = RingBuffer<Double>(capacity: 60)
    @Published var networkOutHistory = RingBuffer<Double>(capacity: 60)
    @Published var battery: BatteryInfo?
    @Published var localIP: String?
    @Published var temperatures: [TemperatureReading] = []
    @Published var fans: [FanInfo] = []
    @Published var smcAvailable = true
    @Published var fanReason: FanGovernor.Reason = .macOS
    @Published var gpu: Double?
    @Published var gpuHistory = RingBuffer<Double>(capacity: 60)

    /// Assigning a @Published value redraws its readers even when it is the same.
    func set<T: Equatable>(_ key: ReferenceWritableKeyPath<LiveStats, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}

/// Redraws only what's inside it when a live number changes.
struct Live<Content: View>: View {
    @ObservedObject private var stats = AppModel.shared.live
    private let content: () -> Content

    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }

    var body: some View { content() }
}

/// What the menu bar item shows. Redrawing a status item is costly (macOS snapshots it for
/// every display), so it publishes only when the text or the symbol really changes.
@MainActor
final class MenuBarLabelModel: ObservableObject {
    static let shared = MenuBarLabelModel(model: .shared)

    @Published private(set) var text = ""
    @Published private(set) var symbol = "square.grid.2x2"
    private var subscription: AnyCancellable?

    init(model: AppModel) {
        update(from: model)
        // Both fire just before the change, so read the values on the next pass.
        subscription = model.objectWillChange.merge(with: model.live.objectWillChange)
            .throttle(for: .milliseconds(50), scheduler: RunLoop.main, latest: true)
            .sink { [weak self, weak model] _ in
                MainActor.assumeIsolated { () -> Void in
                    if let model { self?.update(from: model) }
                }
            }
    }

    private func update(from model: AppModel) {
        let t = model.menuBarText
        if t != text { text = t }
        let wanted = model.keepAwakeActive ? "cup.and.saucer.fill" : model.settings.menuBarSymbol
        guard wanted != lastWanted else { return }
        lastWanted = wanted
        // A typo'd or half-typed symbol name drew nothing, and the menu bar item vanished.
        let s = NSImage(systemSymbolName: wanted, accessibilityDescription: nil) != nil ? wanted : "square.grid.2x2"
        if s != symbol { symbol = s }
    }

    private var lastWanted: String?
}
