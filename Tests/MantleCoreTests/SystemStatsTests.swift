import XCTest
@testable import MantleCore

final class SystemStatsTests: XCTestCase {
    func testCPUUsage() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 200, system: 100, idle: 1700, nice: 0)
        let u = CPUUsage.between(a, b)
        XCTAssertEqual(u.user, 0.1, accuracy: 1e-9)
        XCTAssertEqual(u.system, 0.05, accuracy: 1e-9)
        XCTAssertEqual(u.total, 0.15, accuracy: 1e-9)
    }

    func testCPUUsageNoTimePassedOrReset() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        XCTAssertEqual(CPUUsage.between(a, a), .zero)
        let reset = CPUTicks(user: 1, system: 1, idle: 1, nice: 0)
        XCTAssertEqual(CPUUsage.between(a, reset), .zero)
    }

    func testMemoryFromPages() {
        let m = MemoryStats.fromPages(pageSize: 16384, total: 32 << 30, free: 1000, wired: 100_000, compressed: 50_000,
                                      internal: 600_000, purgeable: 20_000, external: 300_000)
        XCTAssertEqual(m.wired, 100_000 * 16384)
        XCTAssertEqual(m.app, 580_000 * 16384)
        XCTAssertEqual(m.used, (100_000 + 50_000 + 580_000) * 16384)
        XCTAssertEqual(m.usedFraction, Double(m.used) / Double(32 << 30), accuracy: 1e-12)
    }

    func testMemoryUsedNeverExceedsTotal() {
        let m = MemoryStats.fromPages(pageSize: 4096, total: 1000, free: 0, wired: 10, compressed: 10,
                                      internal: 10, purgeable: 50, external: 0)
        XCTAssertEqual(m.app, 0)
        XCTAssertLessThanOrEqual(m.used, m.total)
    }

    func testNetworkRate() {
        let a = NetworkCounters(bytesIn: 1_000, bytesOut: 500, time: 10)
        let b = NetworkCounters(bytesIn: 3_000, bytesOut: 1_500, time: 12)
        XCTAssertEqual(NetworkRate.between(a, b), NetworkRate(inPerSecond: 1000, outPerSecond: 500))
        XCTAssertEqual(NetworkRate.between(b, a), .zero)
        XCTAssertEqual(NetworkRate.between(a, a), .zero)
    }

    func testDisk() {
        let d = DiskStats(total: 1000, available: 250)
        XCTAssertEqual(d.used, 750)
        XCTAssertEqual(d.usedFraction, 0.75)
        XCTAssertEqual(DiskStats(total: 0, available: 0).usedFraction, 0)
    }

    func testBatteryParse() {
        let d: [String: Any] = [
            "Type": "InternalBattery", "Current Capacity": NSNumber(value: 81), "Max Capacity": NSNumber(value: 100),
            "Is Charging": NSNumber(value: false), "Power Source State": "Battery Power",
            "Time to Empty": NSNumber(value: 312),
        ]
        let b = BatteryInfo.parse(d)
        XCTAssertEqual(b?.percent, 81)
        XCTAssertEqual(b?.isPluggedIn, false)
        XCTAssertEqual(b?.minutesRemaining, 312)
    }

    func testBatteryCalculatingAndNonInternal() {
        var d: [String: Any] = [
            "Type": "InternalBattery", "Current Capacity": NSNumber(value: 50), "Max Capacity": NSNumber(value: 100),
            "Is Charging": NSNumber(value: true), "Power Source State": "AC Power", "Time to Full Charge": NSNumber(value: -1),
        ]
        XCTAssertNil(BatteryInfo.parse(d)?.minutesRemaining)
        XCTAssertEqual(BatteryInfo.parse(d)?.isCharging, true)
        d["Type"] = "UPS"
        XCTAssertNil(BatteryInfo.parse(d))
        XCTAssertNil(BatteryInfo.parse(["Type": "InternalBattery"]))
    }

    func testRingBuffer() {
        var r = RingBuffer<Int>(capacity: 3)
        (1...5).forEach { r.append($0) }
        XCTAssertEqual(r.values, [3, 4, 5])
    }

    func testFormatting() {
        XCTAssertEqual(Format.bytes(512.0), "512 B")
        XCTAssertEqual(Format.bytes(1_500.0), "1.5 KB")
        XCTAssertEqual(Format.bytes(250_000_000.0), "250 MB")
        XCTAssertEqual(Format.bytes(34_359_738_368 as UInt64), "34.4 GB")
        XCTAssertEqual(Format.rate(2_000_000), "2.0 MB/s")
        XCTAssertEqual(Format.memory(34_359_738_368), "32.0 GB")
        XCTAssertEqual(Format.memory(536_870_912), "512 MB")
        XCTAssertEqual(Format.percent(0.456), "46%")
        XCTAssertEqual(Format.percent(1.7), "100%")
        XCTAssertEqual(Format.percent(.nan), "0%")
        XCTAssertEqual(Format.duration(minutes: 135), "2h 15m")
        XCTAssertEqual(Format.duration(minutes: 9), "9m")
        XCTAssertEqual(Format.countdown(seconds: 3725), "1:02:05")
        XCTAssertEqual(Format.countdown(seconds: 59.2), "1:00")
        XCTAssertEqual(Format.celsius(64.6), "65°")
    }

    func testOnlyRealLinksCountTowardThroughput() {
        for n in ["en0", "en1", "pdp_ip0"] { XCTAssertTrue(NetworkCounters.countsTowardThroughput(interface: n), n) }
        for n in ["utun3", "ipsec0", "awdl0", "llw0", "bridge0", "lo0", "gif0", "stf0", "anpi0", ""] {
            XCTAssertFalse(NetworkCounters.countsTowardThroughput(interface: n), n)
        }
    }
}
