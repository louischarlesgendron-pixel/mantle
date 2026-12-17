import AppKit
import MantleCore
import MantleSystem

/// Converting files from the shelf: which files are waiting for a format, and running jobs.
@MainActor
final class ConvertModel: ObservableObject {
    static let shared = ConvertModel()

    struct Job: Identifiable, Equatable {
        enum State: Equatable { case running(Double), done(URL, String), failed(String) }
        let id = UUID()
        var input: URL
        var target: ConvertTarget
        var state: State
    }

    /// Files the convert sheet is open for (empty: closed).
    @Published var pending: [URL] = []
    @Published var target: ConvertTarget = .jpeg
    @Published var size: ConvertSize = .original
    @Published var quality: Double = 0.82
    @Published private(set) var jobs: [Job] = []

    /// Formats every pending file can become.
    var options: [ConvertTarget] {
        let lists = pending.map(FileConverter.options(for:))
        guard let first = lists.first else { return [] }
        return first.filter { t in lists.allSatisfy { $0.contains(t) } }
    }

    var running: Bool { jobs.contains { if case .running = $0.state { return true }; return false } }

    static func canConvert(_ url: URL) -> Bool { !FileConverter.options(for: url).isEmpty }

    /// Opens the convert choices for these files (the ones that can be converted).
    func begin(_ urls: [URL]) {
        let usable = urls.filter(Self.canConvert)
        guard !usable.isEmpty else {
            AppModel.shared.showToast("Can't convert that", detail: "Drop images, or .mov / .mp4 recordings", warning: true, page: .shelf)
            return
        }
        // Mixing images and videos: keep the kind there's more of.
        let videos = usable.filter { ConvertSource(url: $0) == .video }
        let images = usable.filter { ConvertSource(url: $0) == .image }
        pending = videos.count > images.count ? videos : images
        if !options.contains(target) { target = options.first ?? .jpeg }
        if !ConvertSize.presets(for: target).contains(size) { size = .standard(for: target) }
    }

    func choose(_ t: ConvertTarget) {
        target = t
        if !ConvertSize.presets(for: t).contains(size) { size = .standard(for: t) }
    }

    func cancel() { pending = [] }

    func start() {
        let files = pending, request = ConvertRequest(target: target, size: size, quality: quality)
        pending = []
        for url in files { run(url, request) }
    }

    /// Converts one file right away with the default size (the context menu's "Convert to").
    func quick(_ url: URL, to t: ConvertTarget) { run(url, ConvertRequest(target: t)) }

    private func run(_ url: URL, _ request: ConvertRequest) {
        let job = Job(input: url, target: request.target, state: .running(0))
        jobs.insert(job, at: 0)
        if jobs.count > 8 { jobs.removeLast(jobs.count - 8) }
        let id = job.id
        Task {
            do {
                let out = try await FileConverter.convert(url, request) { p in
                    Task { @MainActor in ConvertModel.shared.update(id, .running(p)) }
                }
                let change = FileConversion.sizeChange(from: out.originalBytes, to: out.bytes)
                update(id, .done(out.url, change))
                AppModel.shared.mutateShelf { _ = $0.add([out.url]) }
                let result = out.url
                HUDController.shared.show(HUDMessage(
                    title: "Converted to \(request.target.title)",
                    detail: "\(result.lastPathComponent) · \(Format.bytes(out.bytes))" + (change.isEmpty ? "" : " · \(change)"),
                    symbol: "arrow.triangle.2.circlepath",
                    action: { NSWorkspace.shared.activateFileViewerSelecting([result]) },
                    actionHint: "Click to show it in Finder"))
            } catch {
                update(id, .failed(error.localizedDescription))
                AppModel.shared.showToast("Couldn't convert \(url.lastPathComponent)", detail: error.localizedDescription,
                                          warning: true, page: .shelf)
            }
        }
    }

    private func update(_ id: UUID, _ state: Job.State) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        // Progress never goes backwards and never overwrites a finished job.
        if case .running(let p) = state {
            guard case .running(let old) = jobs[i].state, p > old else { return }
        }
        jobs[i].state = state
    }

    func clearFinished() { jobs.removeAll { if case .running = $0.state { return false }; return true } }
}
