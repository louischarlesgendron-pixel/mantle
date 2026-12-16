import Foundation
import MantleCore
import MantleSystem

// Read-only hardware report: `swift run MantleDiag`. Writes nothing to the SMC.
print("Mantle hardware report")
print("======================")
var size = 0
sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
var brand = [CChar](repeating: 0, count: max(size, 1))
sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0)
print("Chip: \(String(cString: brand))")
print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")

if let m = SystemSampler.memory() { print("Memory: \(Format.memory(m.used)) used of \(Format.memory(m.total))") }
if let d = SystemSampler.disk() { print("Disk: \(Format.bytes(d.available)) free of \(Format.bytes(d.total))") }
if let b = SystemSampler.battery() {
    print("Battery: \(b.percent)%, charging \(b.isCharging), cycles \(b.cycleCount.map(String.init) ?? "?"), health \(b.healthPercent.map { "\($0)%" } ?? "?")")
}
print("Local IP: \(SystemSampler.localIPv4() ?? "none")")

guard let smc = try? SMCClient() else {
    print("SMC: could not open AppleSMC")
    exit(1)
}
let keys = smc.allKeys()
print("SMC keys: \(keys.count)")
let temps = smc.temperatures()
print("Temperature sensors: \(temps.count)")
for s in TemperatureSensors.summarize(temps) {
    print(String(format: "  %-8@ avg %5.1f °C  max %5.1f °C  (%ld sensors)", s.group.rawValue, s.average, s.maximum, s.count))
}
print("Hottest CPU: \(smc.hottestCelsius().map { String(format: "%.1f °C", $0) } ?? "unknown")")
print("Fans (FNum): \(smc.fanCount)")
for f in smc.fans() {
    print("  Fan \(f.index): \(Int(f.currentRPM)) rpm (min \(Int(f.minRPM)), max \(Int(f.maxRPM)), target \(f.targetRPM.map { String(Int($0)) } ?? "?")) manual=\(f.isManual)")
}
let fanKeys = keys.filter { $0.hasPrefix("F") }.sorted()
print("Fan-related keys: \(fanKeys.joined(separator: " "))")
for k in ["F0Md", "F0md", "F0Tg", "Ftst", "FS! "] {
    if let v = try? smc.read(k) {
        print("  \(k): type '\(v.type)' bytes \(v.bytes.map { String(format: "%02X", $0) }.joined()) value \(v.number.map { String($0) } ?? "-")")
    } else {
        print("  \(k): not present")
    }
}
print("Fan control looks \(smc.fanCount > 0 && smc.exists("F0Tg") && smc.modeKey(for: 0) != nil ? "SUPPORTED (Apple Silicon keys found)" : "UNSUPPORTED or unknown on this Mac")")
