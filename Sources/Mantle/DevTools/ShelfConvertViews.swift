import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MantleCore
import MantleSystem

/// "Drop to convert" beside the shelf's own drop box: files dropped here join the shelf and
/// the convert choices open for them.
struct ConvertDropZone: View {
    @Environment(\.theme) private var theme
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(targeted ? theme.accentColor : .secondary)
                .rotationEffect(.degrees(targeted ? 180 : 0))
            Text("Drop to convert").font(theme.font(0.9, weight: .medium))
            Text("Images, recordings → GIF").font(theme.font(0.72)).foregroundStyle(QuietText())
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .foregroundStyle(targeted ? theme.accentColor : Color.primary.opacity(0.2)))
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            .fill(targeted ? theme.accentColor.opacity(0.1) : .clear))
        .scaleEffect(targeted ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: targeted)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            loadFileURLs(providers) { list in
                AppModel.shared.mutateShelf { _ = $0.add(list) }
                ConvertModel.shared.begin(list)
            }
            return true
        }
        .help("Convert images or recordings")
    }
}

/// Loads the file URLs of a drop, then calls `done` once on the main thread with all of them.
func loadFileURLs(_ providers: [NSItemProvider], done: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let urls = URLCollector()
    for p in providers {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { urls.append(url) }
            group.leave()
        }
    }
    group.notify(queue: .main) {
        MainActor.assumeIsolated { if !urls.all.isEmpty { done(urls.all) } }
    }
}

private final class URLCollector: @unchecked Sendable {
    private var urls: [URL] = []
    private let lock = NSLock()
    func append(_ u: URL) { lock.lock(); urls.append(u); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

/// The choices for the files waiting to be converted: format, size, quality.
struct ConvertPanel: View {
    @ObservedObject private var convert = ConvertModel.shared
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(theme.accentColor)
                Text(title).font(theme.font(0.92, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { withAnimation(.snappy) { convert.cancel() } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(QuietText())
                }
                .buttonStyle(.borderless).help("Cancel")
            }

            segmented(convert.options, selected: convert.target, label: \.title) { convert.choose($0) }

            HStack {
                Text("Size").font(theme.font(0.85)).foregroundStyle(QuietText())
                Spacer()
                Picker("", selection: $convert.size) {
                    ForEach(ConvertSize.presets(for: convert.target)) { s in
                        Text(sizeTitle(s)).tag(s)
                    }
                }
                .labelsHidden().fixedSize().font(theme.font(0.85)).controlSize(.small)
            }
            if convert.target.isLossy {
                HStack {
                    Text("Quality").font(theme.font(0.85)).foregroundStyle(QuietText())
                    Slider(value: $convert.quality, in: 0.3...1)
                    Text("\(Int(convert.quality * 100))%").font(theme.font(0.8)).monospacedDigit().frame(width: 38, alignment: .trailing)
                }
            }
            HStack {
                Text("Saved next to the original.").font(theme.font(0.74)).foregroundStyle(QuietText())
                Spacer()
                Button("Convert") { withAnimation(.snappy) { convert.start() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(convert.options.isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous).fill(Color.primary.opacity(0.06)))
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var title: String {
        convert.pending.count == 1 ? "Convert \(convert.pending[0].lastPathComponent)" : "Convert \(convert.pending.count) files"
    }

    private func sizeTitle(_ s: ConvertSize) -> String {
        switch convert.target {
        case .mp4: return s.maxSide == 1280 ? "720p (H.264, plays anywhere)" : "1080p (HEVC, smallest)"
        case .gif: return "\(s.maxSide ?? 640) px wide"
        default: return s.title
        }
    }

    /// Glass segmented control, like the Activity page's.
    private func segmented<T: Hashable>(_ items: [T], selected: T, label: KeyPath<T, String>, pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let on = item == selected
                Button { withAnimation(.snappy(duration: 0.22)) { pick(item) } } label: {
                    Text(item[keyPath: label]).font(theme.font(0.82, weight: on ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background { if on { Capsule().fill(Color.white.opacity(0.9)).shadow(color: .black.opacity(0.08), radius: 2, y: 1) } }
                        .foregroundStyle(on ? Color.black : Color.primary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
    }
}

/// Recent conversions with their progress; a finished one can be shown in Finder.
struct ConvertJobsList: View {
    @ObservedObject private var convert = ConvertModel.shared
    @Environment(\.theme) private var theme

    var body: some View {
        if !convert.jobs.isEmpty {
            VStack(spacing: 6) {
                // Only the latest few, so the panel doesn't grow past the screen.
                ForEach(convert.jobs.prefix(3)) { job in row(job) }
                if !convert.running {
                    HStack { Spacer(); Button("Clear list") { withAnimation(.snappy) { convert.clearFinished() } }.buttonStyle(.borderless) }
                }
            }
            .animation(.snappy(duration: 0.25), value: convert.jobs)
        }
    }

    private func row(_ job: ConvertModel.Job) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: job.input.path)).resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(job.input.lastPathComponent) → \(job.target.title)").font(theme.font(0.82)).lineLimit(1).truncationMode(.middle)
                switch job.state {
                case .running(let p):
                    ProgressView(value: p).progressViewStyle(.linear).tint(theme.accentColor)
                case .done(let url, let change):
                    Text([url.lastPathComponent, change].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(theme.font(0.72)).foregroundStyle(QuietText()).lineLimit(1)
                case .failed(let why):
                    Text(why).font(theme.font(0.72)).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if case .done(let url, _) = job.state {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless).help("Show in Finder")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        .onDrag {
            if case .done(let url, _) = job.state { return NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            return NSItemProvider()
        }
    }
}
