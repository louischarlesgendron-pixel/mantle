import Foundation

/// Removes tracking parameters from links. Only http and https links are touched,
/// and a link with nothing to remove comes back exactly as it went in.
public struct URLCleaner: Sendable {
    /// Parameter names removed on every site.
    public var globalParameters: Set<String>
    /// Parameter name prefixes removed on every site, such as "utm_".
    public var globalPrefixes: [String]
    /// Parameters removed only on specific hosts (and their subdomains), because the
    /// same name means something real elsewhere.
    public var hostParameters: [String: Set<String>]

    public init(
        globalParameters: Set<String> = URLCleaner.defaultGlobalParameters,
        globalPrefixes: [String] = ["utm_", "pk_", "mtm_", "hsa_"],
        hostParameters: [String: Set<String>] = URLCleaner.defaultHostParameters
    ) {
        self.globalParameters = globalParameters
        self.globalPrefixes = globalPrefixes
        self.hostParameters = hostParameters
    }

    public static let defaultGlobalParameters: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid",
        "ttclid", "li_fat_id", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp",
        "hsctatracking", "mkt_tok", "igshid", "igsh", "oly_anon_id", "oly_enc_id", "vero_id",
        "_openstat", "wickedid", "rb_clickid", "s_cid", "ef_id", "_branch_match_id", "srsltid",
    ]

    public static let defaultHostParameters: [String: Set<String>] = [
        "youtube.com": ["si", "feature", "pp"],
        "youtu.be": ["si", "feature"],
        "spotify.com": ["si", "context", "nd"],
        "x.com": ["s", "t", "ref_src", "ref_url"],
        "twitter.com": ["s", "t", "ref_src", "ref_url"],
        "instagram.com": ["igsh", "img_index"],
        "amazon.com": ["ref", "ref_", "pf_rd_r", "pf_rd_p", "pd_rd_r", "pd_rd_w", "pd_rd_wg", "content-id", "psc"],
        "linkedin.com": ["trk", "trackingId", "lipi", "midToken", "midSig"],
        "tiktok.com": ["_r", "_t", "is_from_webapp", "sender_device", "sender_web_id"],
        "reddit.com": ["share_id", "rdt"],
    ]

    public struct Result: Equatable, Sendable {
        public let original: String
        public let cleaned: String
        public let removed: [String]
        public var changed: Bool { cleaned != original }
    }

    /// Cleans one link. Returns nil if the text isn't an http(s) link.
    public func clean(_ link: String) -> Result? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !trimmed.isEmpty,
            !trimmed.contains(where: { $0.isWhitespace }),
            var comps = URLComponents(string: trimmed),
            let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = comps.host?.lowercased(), !host.isEmpty
        else { return nil }

        guard let items = comps.percentEncodedQueryItems, !items.isEmpty else {
            return Result(original: trimmed, cleaned: trimmed, removed: [])
        }

        let hostSpecific = parameters(forHost: host)
        var kept: [URLQueryItem] = []
        var removed: [String] = []
        for item in items {
            let name = item.name.removingPercentEncoding ?? item.name
            let lower = name.lowercased()
            let drop = globalParameters.contains(lower)
                || globalPrefixes.contains(where: { lower.hasPrefix($0) })
                || hostSpecific.contains(name) || hostSpecific.contains(lower)
            if drop { removed.append(name) } else { kept.append(item) }
        }

        guard !removed.isEmpty else {
            return Result(original: trimmed, cleaned: trimmed, removed: [])
        }
        comps.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        let cleaned = comps.string ?? trimmed
        return Result(original: trimmed, cleaned: cleaned, removed: removed)
    }

    /// For clipboard use: if the whole text is a single link with trackers, returns the
    /// cleaned link. Otherwise returns nil and the clipboard is left alone.
    public func cleanedClipboardText(_ text: String) -> String? {
        guard let result = clean(text), result.changed else { return nil }
        return result.cleaned
    }

    func parameters(forHost host: String) -> Set<String> {
        var out = Set<String>()
        for (domain, params) in hostParameters where host == domain || host.hasSuffix("." + domain) {
            out.formUnion(params)
        }
        // Regional Amazon stores: amazon.ca, amazon.co.uk, amazon.de and so on.
        let labels = host.split(separator: ".")
        if labels.contains("amazon"), let amazon = hostParameters["amazon.com"] {
            out.formUnion(amazon)
        }
        return out
    }
}
