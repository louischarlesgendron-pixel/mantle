import Foundation

/// A GitHub release as returned by /repos/:owner/:repo/releases/latest.
public struct ReleaseInfo: Codable, Equatable, Sendable {
    public struct Asset: Codable, Equatable, Sendable {
        public var name: String
        public var browserDownloadURL: URL
        public var size: Int

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    public var tagName: String
    public var htmlURL: URL
    public var body: String
    public var draft: Bool
    public var prerelease: Bool
    public var assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", htmlURL = "html_url", body, draft, prerelease, assets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        htmlURL = try c.decode(URL.self, forKey: .htmlURL)
        // GitHub sends null for an empty description.
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? ""
        draft = (try? c.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
        prerelease = (try? c.decodeIfPresent(Bool.self, forKey: .prerelease)) ?? false
        assets = (try? c.decodeIfPresent([Asset].self, forKey: .assets)) ?? []
    }

    public static let zipAssetName = "Mantle.zip"
    public static let checksumAssetName = "Mantle.zip.sha256"

    public var version: AppVersion? { AppVersion(tagName) }
    public var zipAsset: Asset? { assets.first { $0.name == Self.zipAssetName } }
    public var checksumAsset: Asset? { assets.first { $0.name == Self.checksumAssetName } }
    /// Only final, published releases with both files are installable.
    public var isInstallable: Bool { !draft && !prerelease && version != nil && zipAsset != nil && checksumAsset != nil }

    /// Pulls the hash out of a ".sha256" file: "<hex>\n" or "<hex>  Mantle.zip\n".
    public static func parseChecksum(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let hex = first.lowercased()
        return hex.count == 64 && hex.allSatisfy(\.isHexDigit) ? hex : nil
    }
}
