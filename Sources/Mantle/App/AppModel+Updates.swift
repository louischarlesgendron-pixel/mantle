import AppKit
import SwiftUI
import MantleCore
import MantleSystem

/// Where the update process is, for Settings and the notice.
enum UpdateState: Equatable {
    case idle
    case checking
    case available(ReleaseInfo)
    case downloading(Double)
    case installing
    case upToDate
    case failed(String)
}

extension AppModel {
    private static let silentCheckEvery: TimeInterval = 6 * 3600

    var currentVersionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    var currentBuildText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    /// One call from start(): a first check shortly after launch, then every few hours the
    /// app stays open (the 24 h policy still decides whether a check really happens).
    func startUpdateChecks() {
        guard updateTimer == nil else { return }
        // Waiting lets the launch settle and keeps network work out of startup.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            self?.checkForUpdates(userInitiated: false)
        }
        let t = Timer(timeInterval: Self.silentCheckEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForUpdates(userInitiated: false) }
        }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        updateTimer = t
    }

    func checkForUpdates(userInitiated: Bool) {
        switch updateState {
        case .checking, .downloading, .installing: return
        default: break
        }
        if !userInitiated, !UpdateCheckPolicy().shouldCheck(enabled: settings.autoCheckUpdates, lastCheck: settings.lastUpdateCheck) { return }
        if userInitiated { updateState = .checking }
        Task { @MainActor in
            do {
                let release = try await updater.checkLatest()
                settings.lastUpdateCheck = Date()
                guard let latest = release.version, let current = Updater.currentVersion else {
                    throw UpdateError.network("couldn't read versions")
                }
                if userInitiated {
                    // Asking explicitly shows even a skipped version.
                    if latest > current { updateState = .available(release); offer(release) }
                    else { updateState = .upToDate; showToast("Mantle is up to date", detail: "Version \(currentVersionText)", settings: "general") }
                } else if UpdateCheckPolicy.shouldOffer(latest: latest, current: current, skipped: settings.skippedVersion) {
                    updateState = .available(release)
                    offer(release)
                }
            } catch UpdateError.noReleaseYet {
                settings.lastUpdateCheck = Date()
                if userInitiated {
                    updateState = .upToDate
                    showToast("Mantle is up to date", detail: "No newer version has been published", settings: "general")
                }
            } catch {
                // Silent checks stay silent: a flaky network isn't worth a notice.
                if userInitiated {
                    updateState = .failed(error.localizedDescription)
                    showToast("Couldn't check for updates", detail: error.localizedDescription, warning: true, settings: "general")
                }
            }
        }
    }

    private func offer(_ release: ReleaseInfo) {
        guard release.isInstallable else { return }
        HUDController.shared.show(HUDMessage(
            title: "Mantle \(release.version?.description ?? release.tagName) is available",
            symbol: "arrow.down.circle", action: { [weak self] in self?.installUpdate(release) },
            actionHint: "Click to update"))
    }

    func installUpdate(_ release: ReleaseInfo) {
        switch updateState {
        case .downloading, .installing: return
        default: break
        }
        updateState = .downloading(0)
        Task { @MainActor in
            do {
                let app = try await updater.download(release) { p in
                    Task { @MainActor in
                        if case .downloading = self.updateState { self.updateState = .downloading(p) }
                    }
                }
                updateState = .installing
                try updater.installAndRelaunch(newApp: app)
            } catch {
                updateState = .failed(error.localizedDescription)
                showToast("Update failed", detail: error.localizedDescription, warning: true, settings: "general")
            }
        }
    }

    func skipUpdate(_ release: ReleaseInfo) {
        settings.skippedVersion = release.version?.description ?? release.tagName
        updateState = .idle
    }
}


/// A small "Update to 1.2" button that stays in the panel while an update is waiting, so
/// missing the notice doesn't mean missing the update. Shows progress while it installs.
struct UpdatePill: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        switch model.updateState {
        case .available(let release) where release.isInstallable:
            Button { model.installUpdate(release) } label: {
                Label("Update to \(release.version?.description ?? release.tagName)", systemImage: "arrow.down.circle.fill")
                    .font(theme.font(0.82, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(theme.accentColor))
                    .fixedSize()
            }
            .buttonStyle(PressStyle())
            .help("Download and install the new version, then relaunch")
        case .downloading(let p):
            Label("Updating \(Int((p * 100).rounded()))%", systemImage: "arrow.down.circle")
                .font(theme.font(0.82, weight: .medium)).monospacedDigit().fixedSize()
        case .installing:
            Label("Installing…", systemImage: "arrow.triangle.2.circlepath")
                .font(theme.font(0.82, weight: .medium)).fixedSize()
        default:
            EmptyView()
        }
    }
}
