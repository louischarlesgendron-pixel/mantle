import Foundation

/// What a music player says about the current track, checked before use. Titles, artists and
/// albums are written by strangers, so each field arrives separately and numbers are bounded.
public struct TrackFields: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var isPlaying: Bool
    public var position: Double
    public var duration: Double
    public var artworkURL: URL?

    /// name, artist, album, state, position, duration, and (Spotify) the artwork's address.
    public init?(_ fields: [String]) {
        guard fields.count >= 6, !fields[0].isEmpty else { return nil }
        title = fields[0]; artist = fields[1]; album = fields[2]
        isPlaying = fields[3] == "playing"
        position = Self.seconds(fields[4]); duration = Self.seconds(fields[5])
        artworkURL = fields.count > 6 ? Self.spotifyArtwork(fields[6]) : nil
    }

    /// Longer than any track; keeps later conversions to Int safe.
    static let maxSeconds: Double = 10_000_000

    /// AppleScript writes numbers the way the Mac's region does ("12,5"). "nan" and "inf" parse too.
    static func seconds(_ s: String) -> Double {
        let v = Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0
        return v.isFinite ? min(max(0, v), maxSeconds) : 0
    }

    /// Only pictures on Spotify's own image servers, over HTTPS.
    static func spotifyArtwork(_ s: String) -> URL? {
        guard var c = URLComponents(string: s), let host = c.host?.lowercased(),
              c.scheme == "https" || c.scheme == "http",
              ["scdn.co", "spotifycdn.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        c.scheme = "https"
        return c.url
    }
}
