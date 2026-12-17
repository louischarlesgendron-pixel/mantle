import AppKit
import CryptoKit
import Foundation
import MantleCore
import Security

public enum UpdateError: LocalizedError {
    case network(String)
    case noInstallableRelease
    case noReleaseYet
    case checksumMismatch
    case badArchive(String)
    case wrongApp(String)
    case notNewer
    case signature(String)
    case cannotInstallHere
    case installFailed(String)
    case builtElsewhere

    public var errorDescription: String? {
        switch self {
        case .network(let m): return "Couldn't reach GitHub: \(m)"
        case .noInstallableRelease: return "The latest release has no downloadable Mantle.zip."
        case .noReleaseYet: return "No version of Mantle has been published yet."
        case .checksumMismatch: return "The download didn't match its checksum, so it was discarded."
        case .badArchive(let m): return "The update archive is invalid: \(m)"
        case .wrongApp(let m): return "The downloaded app isn't Mantle: \(m)"
        case .notNewer: return "The downloaded app isn't newer than this one."
        case .signature(let m): return "The downloaded app failed its signature check: \(m)"
        case .cannotInstallHere: return "Mantle can only update itself when it runs as Mantle.app. This looks like a development build."
        case .installFailed(let m): return "Couldn't install the update: \(m). Your current Mantle was left as it was."
        case .builtElsewhere:
            return "This Mantle was built from source with a different signature, so it can't verify the release. Reinstall with the install command (curl …/install.sh | bash), or run git pull and ./scripts/install-from-source.sh."
        }
    }
}

/// Finds, downloads, verifies and installs new Mantle releases from GitHub.
public final class Updater: NSObject, @unchecked Sendable {
    public static let repo = "louischarlesgendron-pixel/mantle"

    /// GitHub's "latest release" endpoint. Test copies (debug hooks on) may point it at a local
    /// stand-in with MANTLE_UPDATE_URL, so the whole update can be tried without publishing.
    static var latestURL: URL {
        let env = ProcessInfo.processInfo.environment
        if env["MANTLE_DEBUG_HOOKS"] == "1", let s = env["MANTLE_UPDATE_URL"], let u = URL(string: s) { return u }
        return URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    }
    public static let bundleID = "app.mantle.Mantle"

    private let session: URLSession
    // Keeps the progress observers alive while downloads run.
    private let progressObservers = Locked<[NSKeyValueObservation]>([])

    public override init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        session = URLSession(configuration: cfg)
        super.init()
    }

    // MARK: Check

    public static var currentVersion: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }

    public func checkLatest() async throws -> ReleaseInfo {
        var req = URLRequest(url: Self.latestURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Mantle-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: req) } catch { throw UpdateError.network(error.localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw UpdateError.network("no response") }
        // /releases/latest already skips drafts and prereleases; 404 means none published yet.
        guard http.statusCode == 200 else { throw http.statusCode == 404 ? UpdateError.noReleaseYet : UpdateError.network("HTTP \(http.statusCode)") }
        guard let release = try? JSONDecoder().decode(ReleaseInfo.self, from: data) else { throw UpdateError.network("unexpected reply") }
        // Check again ourselves in case GitHub's answer ever includes one.
        guard !release.draft, !release.prerelease else { throw UpdateError.noInstallableRelease }
        return release
    }

    // MARK: Download and verify

    /// Returns the URL of a verified Mantle.app inside a fresh temp folder.
    public func download(_ release: ReleaseInfo, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard release.isInstallable, let zip = release.zipAsset, let sum = release.checksumAsset,
              let newVersion = release.version else { throw UpdateError.noInstallableRelease }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("MantleUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let sumURL = work.appendingPathComponent("Mantle.zip.sha256")
            try await fetch(sum.browserDownloadURL, to: sumURL, progress: nil)
            let expected = (try? String(contentsOf: sumURL, encoding: .utf8)).flatMap(ReleaseInfo.parseChecksum)
            guard let expected else { throw UpdateError.badArchive("unreadable checksum file") }

            let zipURL = work.appendingPathComponent("Mantle.zip")
            try await fetch(zip.browserDownloadURL, to: zipURL, progress: progress)
            guard try Self.sha256(of: zipURL) == expected else { throw UpdateError.checksumMismatch }

            let out = work.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try Self.run("/usr/bin/ditto", ["-x", "-k", zipURL.path, out.path], onFail: { UpdateError.badArchive($0) })
            let app = out.appendingPathComponent("Mantle.app")
            try Self.validate(app: app, newerThan: Self.currentVersion, expecting: newVersion)
            return app
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    private func fetch(_ url: URL, to dest: URL, progress: (@Sendable (Double) -> Void)?) async throws {
        var req = URLRequest(url: url)
        req.setValue("Mantle-Updater", forHTTPHeaderField: "User-Agent")
        do {
            // A download task streams to disk, and its Progress object reports without us reading bytes.
            let file: URL = try await withCheckedThrowingContinuation { cont in
                let task = session.downloadTask(with: req) { tmp, response, error in
                    if let error { return cont.resume(throwing: UpdateError.network(error.localizedDescription)) }
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let tmp else {
                        return cont.resume(throwing: UpdateError.network("download failed"))
                    }
                    // The temp file vanishes when this closure returns, so move it now.
                    let keep = dest.appendingPathExtension("part")
                    try? FileManager.default.removeItem(at: keep)
                    do { try FileManager.default.moveItem(at: tmp, to: keep); cont.resume(returning: keep) }
                    catch { cont.resume(throwing: UpdateError.network(error.localizedDescription)) }
                }
                if let progress {
                    let obs = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
                    progressObservers.withLock { $0.append(obs) }
                }
                task.resume()
            }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: file, to: dest)
            progress?(1)
        } catch let e as UpdateError { throw e } catch { throw UpdateError.network(error.localizedDescription) }
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The new bundle must be Mantle, newer, and validly signed. A copy installed from a
    /// Developer ID release also requires that team (see `requiredTeamID`). The download was
    /// already matched against its release's SHA-256, fetched over HTTPS from GitHub.
    static func validate(app: URL, newerThan current: AppVersion?, expecting tag: AppVersion) throws {
        guard let bundle = Bundle(url: app) else { throw UpdateError.wrongApp("Mantle.app is missing from the archive") }
        guard bundle.bundleIdentifier == bundleID else { throw UpdateError.wrongApp("unexpected bundle id") }
        guard let v = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init) else {
            throw UpdateError.wrongApp("no version")
        }
        // The app's own version must agree with the release tag, and beat the running one.
        guard v == tag else { throw UpdateError.wrongApp("version \(v) doesn't match the release \(tag)") }
        if let current, !(v > current) { throw UpdateError.notNewer }

        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else {
            throw UpdateError.signature("couldn't read the code signature")
        }
        var requirement: SecRequirement?
        if let team = requiredTeamID() {
            guard let text = UpdateTrust.requirement(teamID: team),
                  SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else {
                throw UpdateError.signature("bad requirement")
            }
        }
        // Strict + nested checks so a tampered helper inside the bundle is caught too.
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else {
            let why = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            if requirement == nil { throw UpdateError.signature(why) }
            // This copy is signed by a developer team the release isn't (usually a copy built
            // from source with someone's own certificate). Say how to update it instead.
            throw UpdateError.builtElsewhere
        }
    }

    /// The team updates must be signed by: the one release.sh recorded in this copy's
    /// Info.plist when it was released with a Developer ID. Nil for ad-hoc releases and builds
    /// from a clone. (Not the team that signed the running copy: a build signed with a
    /// developer's own certificate must still accept the published releases.)
    static func requiredTeamID() -> String? {
        let t = (Bundle.main.object(forInfoDictionaryKey: "MantleUpdateTeam") as? String)?.trimmingCharacters(in: .whitespaces)
        return (t?.isEmpty ?? true) ? nil : t
    }

    // MARK: Install

    /// Swaps the running app for `newApp` and relaunches. Doesn't return on success.
    @MainActor
    public func installAndRelaunch(newApp: URL) throws {
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app", Bundle.main.bundleIdentifier == Self.bundleID else { throw UpdateError.cannotInstallHere }
        let fm = FileManager.default
        let parent = current.deletingLastPathComponent()

        if fm.isWritableFile(atPath: parent.path) {
            // Back up next to the app (same volume), so moving the old copy aside is an instant
            // rename that can always be undone, never a copy that could fail halfway.
            let backup = parent.appendingPathComponent(".Mantle-old-\(UUID().uuidString).app")
            do {
                try fm.moveItem(at: current, to: backup)
            } catch { throw UpdateError.installFailed(error.localizedDescription) }
            do {
                // Same-volume moves are atomic; across volumes this copies, so we check the result.
                try fm.moveItem(at: newApp, to: current)
            } catch {
                try? fm.removeItem(at: current)
                try? fm.moveItem(at: backup, to: current)
                throw UpdateError.installFailed(error.localizedDescription)
            }
            try? fm.removeItem(at: backup)
        } else {
            try installWithPrivileges(newApp: newApp, current: current)
        }
        relaunch(current)
    }

    @MainActor
    private func installWithPrivileges(newApp: URL, current: URL) throws {
        // Paths go into AppleScript string literals (backslash and quote escaped), then
        // `quoted form of` makes them safe shell words.
        func literal(_ p: String) -> String {
            "\"" + p.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let script = """
        set dstPath to \(literal(current.path))
        set src to quoted form of \(literal(newApp.path))
        set dst to quoted form of dstPath
        set bak to quoted form of (dstPath & ".mantle-old")
        do shell script "/bin/rm -rf " & bak & " && /bin/mv " & dst & " " & bak & " && (/usr/bin/ditto " & src & " " & dst & " && /bin/rm -rf " & bak & " || (/bin/rm -rf " & dst & "; /bin/mv " & bak & " " & dst & "; exit 1))" with administrator privileges
        """
        guard let apple = NSAppleScript(source: script) else { throw UpdateError.installFailed("couldn't prepare the installer") }
        var err: NSDictionary?
        apple.executeAndReturnError(&err)
        if let err {
            let msg = (err[NSAppleScript.errorMessage] as? String) ?? "administrator permission was not granted"
            throw UpdateError.installFailed(msg)
        }
    }

    @MainActor
    private func relaunch(_ app: URL) {
        // The path is an argument ($1), never part of the script text.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        if ProcessInfo.processInfo.environment["MANTLE_DEBUG_HOOKS"] == "1" {
            // A test copy relaunches with its own environment (settings folder, hooks), never
            // as a plain `open` that would start with the real settings.
            p.arguments = ["-c", "sleep 1; exec \"$1/Contents/MacOS/Mantle\" --notch-anywhere", "sh", app.path]
        } else {
            p.arguments = ["-c", "sleep 1; /usr/bin/open \"$1\"", "sh", app.path]
        }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: Helpers

    private static func run(_ tool: String, _ args: [String], onFail: (String) -> UpdateError) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { throw onFail(error.localizedDescription) }
        let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw onFail(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

/// A tiny lock-protected box (NSLock is not Sendable on its own).
final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ v: T) { value = v }
    func withLock<R>(_ body: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return body(&value) }
}
