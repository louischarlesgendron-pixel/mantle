import Foundation

/// A snapshot of the Wi-Fi link (CoreWLAN).
public struct WiFiReading: Equatable, Sendable {
    /// Signal strength in dBm (-30 is superb, -90 barely there).
    public var rssi: Int
    /// Background noise in dBm.
    public var noise: Int
    /// The rate the Mac is sending at, Mbps.
    public var transmitRate: Double
    public var channel: Int?
    public var band: WiFiBand?
    public var channelWidth: Int?
    public var standard: String?
    public var security: String?
    /// nil unless Mantle may see it (macOS hides network names without Location access).
    public var networkName: String?
    public var interfaceName: String?

    public init(rssi: Int, noise: Int, transmitRate: Double, channel: Int? = nil, band: WiFiBand? = nil,
                channelWidth: Int? = nil, standard: String? = nil, security: String? = nil,
                networkName: String? = nil, interfaceName: String? = nil) {
        self.rssi = rssi; self.noise = noise; self.transmitRate = transmitRate; self.channel = channel
        self.band = band; self.channelWidth = channelWidth; self.standard = standard; self.security = security
        self.networkName = networkName; self.interfaceName = interfaceName
    }

    /// Signal above the noise, in dB. The number that decides how good the link really is.
    public var snr: Int { rssi - noise }

    public var quality: WiFiQuality { WiFiQuality.rate(rssi: rssi, noise: noise) }
}

public enum WiFiBand: String, Sendable {
    case ghz2 = "2.4 GHz", ghz5 = "5 GHz", ghz6 = "6 GHz"
}

public enum WiFiQuality: Int, Comparable, Sendable {
    case poor = 1, fair, good, excellent

    public static func < (a: WiFiQuality, b: WiFiQuality) -> Bool { a.rawValue < b.rawValue }

    /// Rated on both signal and signal-to-noise: a strong signal in a noisy room is still poor.
    public static func rate(rssi: Int, noise: Int) -> WiFiQuality {
        // A noise reading of 0 means "unknown": judge on signal alone.
        let snr = noise < 0 ? rssi - noise : 40
        let bySignal: WiFiQuality = rssi >= -55 ? .excellent : rssi >= -67 ? .good : rssi >= -75 ? .fair : .poor
        let byNoise: WiFiQuality = snr >= 40 ? .excellent : snr >= 25 ? .good : snr >= 15 ? .fair : .poor
        return min(bySignal, byNoise)
    }

    public var title: String {
        switch self {
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .fair: return "Fair"
        case .poor: return "Poor"
        }
    }

    /// Bars to draw, 1...4.
    public var bars: Int { rawValue }

    public var advice: String {
        switch self {
        case .excellent: return "Great for video calls and big downloads."
        case .good: return "Fine for calls and streaming."
        case .fair: return "Calls may stutter. Moving closer to the router helps."
        case .poor: return "Expect drops. Move closer to the router or use 5 GHz."
        }
    }

    /// From a channel number (the 6 GHz band reuses low numbers, so the band must be known).
    public static func band(channel: Int, isSixGHz: Bool = false) -> WiFiBand {
        if isSixGHz { return .ghz6 }
        return channel <= 14 ? .ghz2 : .ghz5
    }
}
