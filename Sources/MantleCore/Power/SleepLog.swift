import Foundation

/// One line of `pmset -g log` that matters for sleep: the Mac went to sleep, woke up for
/// you, or woke briefly in the dark (Power Nap, network, hardware) and went back to sleep.
public struct PowerEvent: Equatable, Sendable {
    public enum Kind: String, Sendable { case sleep, wake, darkWake }
    public var date: Date
    public var kind: Kind
    /// Battery percent at that moment, when the line says.
    public var charge: Int?
    /// Running on battery (false: on the charger), when the line says.
    public var onBattery: Bool?
    /// Why it woke or slept ("SMC.OutboxNotEmpty", "Clamshell Sleep").
    public var reason: String?

    public init(date: Date, kind: Kind, charge: Int? = nil, onBattery: Bool? = nil, reason: String? = nil) {
        self.date = date; self.kind = kind; self.charge = charge; self.onBattery = onBattery; self.reason = reason
    }
}

/// From going to sleep until you woke the Mac.
public struct SleepSession: Identifiable, Equatable, Sendable {
    public var id: Date { start }
    public var start: Date
    public var end: Date
    public var chargeAtSleep: Int?
    public var chargeAtWake: Int?
    /// Every event in the session said "Using Batt": the charge drop is real drain.
    public var onBatteryThroughout: Bool
    /// Times it woke in the dark without you.
    public var darkWakes: Int
    /// Why it woke in the dark, friendliest name first by count.
    public var reasons: [(name: String, count: Int)]

    public static func == (a: SleepSession, b: SleepSession) -> Bool {
        a.start == b.start && a.end == b.end && a.chargeAtSleep == b.chargeAtSleep && a.chargeAtWake == b.chargeAtWake
            && a.onBatteryThroughout == b.onBatteryThroughout && a.darkWakes == b.darkWakes
            && a.reasons.map(\.name) == b.reasons.map(\.name) && a.reasons.map(\.count) == b.reasons.map(\.count)
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Percent lost while asleep, only when it was on battery the whole time.
    public var chargeLost: Int? {
        guard onBatteryThroughout, let a = chargeAtSleep, let b = chargeAtWake else { return nil }
        return max(0, a - b)
    }

    /// Percent per hour.
    public var drainPerHour: Double? {
        guard let lost = chargeLost, duration >= 600 else { return nil }
        return Double(lost) / (duration / 3600)
    }

    public enum Verdict: String, Sendable { case normal, moderate, high, charging }

    /// About 1% an hour asleep is typical for a recent MacBook; well above that, something
    /// keeps waking it.
    public var verdict: Verdict {
        guard let rate = drainPerHour else { return .charging }
        if rate >= 1.5 { return .high }
        if rate >= 0.7 { return .moderate }
        return .normal
    }
}

public enum SleepLog {
    public static let path = "/usr/bin/pmset"
    public static let arguments = ["-g", "log"]

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f
    }()

    /// The sleep, wake and dark-wake lines, oldest first.
    /// Lines look like:
    /// `2025-06-10 22:00:46 -0700 DarkWake  \tDarkWake from Deep Idle [CDNP] : due to smc.70070000 wifibt SMC.OutboxNotEmpty/ Using BATT (Charge:90%) 6 secs`
    public static func events(from text: String) -> [PowerEvent] {
        var out: [PowerEvent] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            // Cheap check first: the log has thousands of lines about other things.
            guard raw.count > 27, raw.contains("Sleep") || raw.contains("Wake") else { continue }
            let line = String(raw)
            let stamp = String(line.prefix(25))
            guard let date = dateFormatter.date(from: stamp) else { continue }
            let rest = line.dropFirst(25).drop(while: { $0 == " " })
            // "Wake Requests" follows every sleep and lists timers; nothing woke up.
            if rest.hasPrefix("Wake Requests") { continue }
            let typeEnd = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) ?? rest.endIndex
            let kind: PowerEvent.Kind
            switch rest[..<typeEnd] {
            case "Sleep": kind = .sleep
            case "Wake": kind = .wake
            case "DarkWake": kind = .darkWake
            default: continue
            }
            let details = String(rest[typeEnd...])
            let (charge, onBattery) = chargeInfo(details)
            out.append(PowerEvent(date: date, kind: kind, charge: charge, onBattery: onBattery,
                                  reason: reason(details, kind: kind)))
        }
        return out.sorted { $0.date < $1.date }
    }

    /// "Using BATT (Charge:90%)" → (90, true); "Using AC (Charge:100%)" → (100, false).
    static func chargeInfo(_ s: String) -> (Int?, Bool?) {
        guard let using = s.range(of: "Using ", options: .caseInsensitive) else { return (nil, nil) }
        let after = s[using.upperBound...]
        let source = after.prefix(while: { $0.isLetter }).lowercased()
        let onBattery: Bool? = source.hasPrefix("batt") ? true : source.hasPrefix("ac") ? false : nil
        var charge: Int?
        if let c = after.range(of: "Charge:", options: .caseInsensitive) {
            let digits = after[c.upperBound...].drop(while: { $0 == " " }).prefix(while: \.isNumber)
            charge = Int(digits).flatMap { (0...100).contains($0) ? $0 : nil }
        }
        return (charge, onBattery)
    }

    /// The raw reason: what follows "due to" (wakes) or the quoted name (sleeps).
    static func reason(_ s: String, kind: PowerEvent.Kind) -> String? {
        guard let due = s.range(of: "due to ") else { return nil }
        var r = s[due.upperBound...]
        if let using = r.range(of: " Using ") { r = r[..<using.lowerBound] }
        if kind == .sleep, r.hasPrefix("'"), let close = r.dropFirst().firstIndex(of: "'") {
            return String(r[r.index(after: r.startIndex)..<close])
        }
        let trimmed = r.trimmingCharacters(in: CharacterSet(charactersIn: " /:"))
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A name a person understands for a dark-wake reason.
    public static func friendlyReason(_ raw: String) -> String {
        let r = raw.lowercased()
        if r.contains("useractivity") || r.contains("hid") || r.contains("lid") || r.contains("pwrbtn") || r.contains("power button") {
            return "You (lid, key or button)"
        }
        if r.contains("wifibt") || r.contains("wifi") || r.contains("arpt") || r.contains("wlan") || r.contains("bluetooth") {
            return "Wi-Fi or Bluetooth"
        }
        if r.contains("maintenance") || r.contains("rtc") || r.contains("powernap") { return "Scheduled maintenance" }
        if r.contains("outboxnotempty") || r.contains("smc") || r.contains("spmi") || r.contains("ec.") { return "Hardware events" }
        if r.contains("usb") || r.contains("xhc") { return "USB devices" }
        if r.contains("network") || r.contains("tcpkeepalive") || r.contains("enet") { return "Network" }
        if r.contains("battery") || r.contains("acattach") || r.contains("ac ") { return "Charger plugged or unplugged" }
        let first = raw.split(whereSeparator: { $0 == " " || $0 == "/" }).first.map(String.init) ?? raw
        return first.isEmpty ? "Other" : first
    }

    /// Groups events into sleeps that ended with you waking the Mac. Sleeps shorter than
    /// `minimum` (a few minutes with the lid closed) are left out. Newest first.
    public static func sessions(_ events: [PowerEvent], minimum: TimeInterval = 15 * 60,
                                limit: Int = 14) -> [SleepSession] {
        var out: [SleepSession] = []
        var open: SleepSession?
        var tally: [String: Int] = [:]
        for e in events {
            switch e.kind {
            case .sleep:
                if open == nil {
                    open = SleepSession(start: e.date, end: e.date, chargeAtSleep: e.charge, chargeAtWake: nil,
                                        onBatteryThroughout: e.onBattery ?? false, darkWakes: 0, reasons: [])
                    tally = [:]
                } else if e.onBattery == false {
                    open?.onBatteryThroughout = false
                }
            case .darkWake:
                guard open != nil else { continue }
                open?.darkWakes += 1
                if e.onBattery == false { open?.onBatteryThroughout = false }
                tally[friendlyReason(e.reason ?? ""), default: 0] += 1
            case .wake:
                guard var s = open else { continue }
                s.end = e.date
                s.chargeAtWake = e.charge
                if e.onBattery == false { s.onBatteryThroughout = false }
                s.reasons = tally.map { (name: $0.key, count: $0.value) }
                    .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
                if s.duration >= minimum { out.append(s) }
                open = nil
            }
        }
        return Array(out.reversed().prefix(limit))
    }
}

public extension Format {
    /// "7 h 48 min", "42 min".
    static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let m = max(0, Int((seconds / 60).rounded()))
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}
