import Foundation
import CoreWLAN
import MantleCore

/// The Wi-Fi link, read through CoreWLAN (public). macOS hides the network's name from apps
/// without Location access, so `networkName` is usually nil; everything else is readable.
public enum WiFiSampler {
    public static func read() -> WiFiReading? {
        guard let iface = CWWiFiClient.shared().interface(), iface.powerOn() else { return nil }
        let rssi = iface.rssiValue()
        guard rssi != 0 else { return nil }  // on, but not joined to a network
        let channel = iface.wlanChannel()
        let bandRaw = channel?.channelBand.rawValue ?? 0
        let band: WiFiBand? = bandRaw == 1 ? WiFiBand.ghz2 : bandRaw == 2 ? WiFiBand.ghz5 : bandRaw == 3 ? WiFiBand.ghz6
            : channel.map { WiFiQuality.band(channel: $0.channelNumber) }
        let widths = [1: 20, 2: 40, 3: 80, 4: 160, 5: 320]
        return WiFiReading(rssi: rssi, noise: iface.noiseMeasurement(), transmitRate: iface.transmitRate(),
                           channel: channel?.channelNumber, band: band,
                           channelWidth: channel.flatMap { widths[$0.channelWidth.rawValue] },
                           standard: standard(iface.activePHYMode().rawValue),
                           security: security(iface.security().rawValue),
                           networkName: iface.ssid(), interfaceName: iface.interfaceName)
    }

    /// CWPHYMode, by raw value so newer modes don't need a newer SDK.
    static func standard(_ raw: Int) -> String? {
        switch raw {
        case 1: return "802.11a"
        case 2: return "802.11b"
        case 3: return "802.11g"
        case 4: return "Wi-Fi 4 (802.11n)"
        case 5: return "Wi-Fi 5 (802.11ac)"
        case 6: return "Wi-Fi 6 (802.11ax)"
        case 7: return "Wi-Fi 7 (802.11be)"
        default: return nil
        }
    }

    /// CWSecurity, by raw value.
    static func security(_ raw: Int) -> String? {
        switch raw {
        case 0: return "None (open)"
        case 1, 6: return "WEP (outdated)"
        case 2, 3, 7, 8: return "WPA"
        case 4, 9: return "WPA2"
        case 5, 10: return "WPA2/WPA3"
        case 11, 12: return "WPA3"
        case 13: return "WPA2/WPA3"
        case 14, 15: return "Enhanced Open"
        default: return nil
        }
    }
}

/// Command-line readers for the on-demand pages. Both block: call them off the main thread.
public enum PowerTools {
    /// Per-app network byte counters from `nettop` (nil if it failed).
    public static func netTopSample() -> [NetTopSample]? {
        guard let r = try? ToolRunner.run(NetTop.path, NetTop.arguments, timeout: 5), !r.timedOut, r.status == 0 else { return nil }
        return NetTop.parse(r.output)
    }

    /// The last nights from `pmset -g log`.
    public static func sleepSessions() -> [SleepSession]? {
        guard let r = try? ToolRunner.run(SleepLog.path, SleepLog.arguments, timeout: 30), !r.timedOut else { return nil }
        return SleepLog.sessions(SleepLog.events(from: r.output))
    }
}
