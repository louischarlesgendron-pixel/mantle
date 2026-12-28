import AppKit
import MantleCore

/// What Spotify or Music is playing, read with AppleScript (macOS asks once for permission
/// to control each app). Checked only while the panel is open and shows Now Playing.
struct NowPlayingInfo: Equatable {
    enum Player: String { case spotify = "Spotify", music = "Music" }
    var player: Player
    var title: String
    var artist: String
    var album: String
    var isPlaying: Bool
    var position: Double
    var duration: Double
    var artworkURL: URL?
    var artwork: NSImage?
    /// When `position` was read, so the progress bar can move on its own between reads.
    var readAt = Date()

    static func == (a: Self, b: Self) -> Bool {
        a.player == b.player && a.title == b.title && a.artist == b.artist && a.isPlaying == b.isPlaying
            && Int(a.position) == Int(b.position) && a.duration == b.duration && a.artworkURL == b.artworkURL
            && (a.artwork == nil) == (b.artwork == nil)
    }
}

@MainActor
final class NowPlayingController: ObservableObject {
    @Published private(set) var info: NowPlayingInfo?
    /// Set when macOS refused control of the player (Automation permission off).
    @Published private(set) var permissionDenied: NowPlayingInfo.Player?

    private let queue = DispatchQueue(label: "app.mantle.nowplaying", qos: .userInitiated)
    private var artworkCache: (key: String, image: NSImage)?
    /// The track whose artwork was last looked up, so a track without any isn't
    /// looked up again (an AppleScript or download) on every refresh.
    private var artworkTried: String?
    private var busy = false
    /// Callers who need a read newer than the one already on its way.
    private var waiting: [@MainActor () -> Void] = []

    private static let bundleIDs: [(NowPlayingInfo.Player, String)] = [
        (.spotify, "com.spotify.client"), (.music, "com.apple.Music"),
    ]

    /// Running players, most likely first. Never launches one: AppleScript would.
    private var runningPlayers: [NowPlayingInfo.Player] {
        Self.bundleIDs.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.1).isEmpty }.map(\.0)
    }

    /// `then` runs on the main thread after a read that began no earlier than this call (not if
    /// no player is open). A read already on its way is let finish, then another is made.
    func refresh(then: (@MainActor () -> Void)? = nil) {
        guard !busy else {
            if let then { waiting.append(then) }
            return
        }
        let players = runningPlayers
        guard !players.isEmpty else { info = nil; return }
        busy = true
        queue.async { [weak self] in
            var found: NowPlayingInfo?
            var denied: NowPlayingInfo.Player?
            // Prefer whichever is playing; otherwise the first with a track.
            var paused: NowPlayingInfo?
            for p in players {
                switch Self.read(p) {
                case .success(let i?): if i.isPlaying { found = i } else if paused == nil { paused = i }
                case .success(nil): break
                case .failure: denied = p
                }
                if found != nil { break }
            }
            let result = found ?? paused
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    guard let self else { return }
                    self.busy = false
                    if self.permissionDenied != denied { self.permissionDenied = denied }
                    self.apply(result)
                    then?()
                    if !self.waiting.isEmpty {
                        let next = self.waiting
                        self.waiting = []
                        self.refresh { next.forEach { $0() } }
                    }
                }
            }
        }
    }

    private func apply(_ new: NowPlayingInfo?) {
        guard var new else { if info != nil { info = nil }; return }
        let key = "\(new.player.rawValue)|\(new.title)|\(new.album)"
        if let cached = artworkCache, cached.key == key { new.artwork = cached.image }
        if new != info { info = new }
        if new.artwork == nil, artworkTried != key {
            artworkTried = key
            loadArtwork(for: new, key: key)
        }
    }

    private func loadArtwork(for i: NowPlayingInfo, key: String) {
        if i.player == .music {
            queue.async { [weak self] in
                let image = Self.musicArtwork()
                DispatchQueue.main.async { MainActor.assumeIsolated { () -> Void in self?.showArtwork(image, key: key) } }
            }
        } else if let url = i.artworkURL {
            let request = URLRequest(url: url, timeoutInterval: 15)
            URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
                // Covers are well under a megabyte.
                let image = data.flatMap { $0.count <= 10_000_000 ? NSImage(data: $0) : nil }
                DispatchQueue.main.async { MainActor.assumeIsolated { () -> Void in self?.showArtwork(image, key: key) } }
            }.resume()
        }
    }

    private func showArtwork(_ image: NSImage?, key: String) {
        guard let image else { return }
        artworkCache = (key, image)
        if var cur = info, "\(cur.player.rawValue)|\(cur.title)|\(cur.album)" == key {
            cur.artwork = image
            info = cur
        }
    }

    // MARK: Controls

    enum Command { case playPause, next, previous }

    func send(_ c: Command) {
        guard let player = info?.player ?? runningPlayers.first else { return MediaKeys.press(c) }
        let verb: String
        switch c {
        case .playPause: verb = "playpause"
        case .next: verb = "next track"
        case .previous: verb = "previous track"
        }
        let id = Self.bundleIDs.first { $0.0 == player }!.1
        queue.async { [weak self] in
            _ = Self.run("tell application id \"\(id)\" to \(verb)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated { () -> Void in self?.refresh() }
            }
        }
        // Feels instant: flip the play state now, the next read confirms it.
        if c == .playPause, var i = info { i.isPlaying.toggle(); info = i }
    }

    func seek(to seconds: Double) {
        guard let i = info else { return }
        let id = Self.bundleIDs.first { $0.0 == i.player }!.1
        queue.async { _ = Self.run("tell application id \"\(id)\" to set player position to \(max(0, seconds))") }
    }

    func openPlayer() {
        guard let p = info?.player, let id = Self.bundleIDs.first(where: { $0.0 == p })?.1,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return }
        app.activate()
    }

    // MARK: AppleScript

    private struct Denied: Error {}

    /// Compiled once and reused (only ever touched on `queue`).
    nonisolated(unsafe) private static var compiled: [String: NSAppleScript] = [:]

    nonisolated private static func run(_ source: String) -> Result<NSAppleEventDescriptor, Denied> {
        var error: NSDictionary?
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let s = NSAppleScript(source: source) else { return .failure(Denied()) }
            s.compileAndReturnError(nil)
            if compiled.count > 20 { compiled.removeAll() }
            compiled[source] = s
            script = s
        }
        let out = script.executeAndReturnError(&error)
        if let error, (error[NSAppleScript.errorNumber] as? Int) == -1743 { return .failure(Denied()) }
        return .success(out)
    }

    /// One round trip. A list, not one joined string: a title could contain any separator.
    nonisolated private static func read(_ p: NowPlayingInfo.Player) -> Result<NowPlayingInfo?, Denied> {
        let source: String
        switch p {
        case .spotify:
            source = """
            tell application id "com.spotify.client"
              if player state is stopped then return {}
              set t to current track
              return {(get name of t), (get artist of t), (get album of t), (player state as string), (player position as string), ((duration of t) / 1000 as string), (get artwork url of t)}
            end tell
            """
        case .music:
            source = """
            tell application id "com.apple.Music"
              if player state is stopped then return {}
              set t to current track
              return {(get name of t), (get artist of t), (get album of t), (player state as string), (player position as string), (duration of t as string)}
            end tell
            """
        }
        switch run(source) {
        case .failure(let e): return .failure(e)
        case .success(let d):
            guard d.numberOfItems > 0 else { return .success(nil) }
            let fields = (1...d.numberOfItems).map { d.atIndex($0)?.stringValue ?? "" }
            guard let t = TrackFields(fields) else { return .success(nil) }
            return .success(NowPlayingInfo(player: p, title: t.title, artist: t.artist, album: t.album,
                                           isPlaying: t.isPlaying, position: t.position, duration: t.duration,
                                           artworkURL: t.artworkURL, artwork: nil))
        }
    }

    nonisolated private static func musicArtwork() -> NSImage? {
        guard case .success(let d) = run("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track") else { return nil }
        return NSImage(data: d.data)
    }
}

/// The keyboard's play/next/previous keys, for players Mantle can't read (a browser tab).
enum MediaKeys {
    static func press(_ c: NowPlayingController.Command) {
        let key: Int32
        switch c {
        case .playPause: key = 16 // NX_KEYTYPE_PLAY
        case .next: key = 17      // NX_KEYTYPE_NEXT
        case .previous: key = 18  // NX_KEYTYPE_PREVIOUS
        }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | (down ? 0xA00 : 0xB00))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
