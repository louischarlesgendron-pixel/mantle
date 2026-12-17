import XCTest
@testable import MantleCore

final class ProcessUsageTests: XCTestCase {
    func testRatesBetweenTwoSamples() {
        let a = [ProcessSample(pid: 1, name: "Safari", cpuTime: 1_000_000_000, memory: 100, energy: 0, gpuTime: 0)]
        let b = [ProcessSample(pid: 1, name: "Safari", cpuTime: 2_000_000_000, memory: 200,
                               energy: 6_000_000_000, gpuTime: 500_000_000)]
        let u = ProcessUsage.between(a, b, interval: 2)[0]
        XCTAssertEqual(u.cpu, 0.5, accuracy: 1e-9)        // 1 s of CPU in 2 s
        XCTAssertEqual(u.gpu, 0.25, accuracy: 1e-9)
        XCTAssertEqual(u.power, 3, accuracy: 1e-9)        // 6 J in 2 s
        XCTAssertEqual(u.memory, 200)
    }

    func testNewOrReusedPidsHaveNoRateYet() {
        let a = [ProcessSample(pid: 7, name: "Old", cpuTime: 9_000_000_000, memory: 1)]
        let b = [ProcessSample(pid: 7, name: "New", cpuTime: 1_000_000_000, memory: 5),
                 ProcessSample(pid: 8, name: "Fresh", cpuTime: 5_000_000_000, memory: 5)]
        let u = ProcessUsage.between(a, b, interval: 1)
        XCTAssertEqual(u.map(\.cpu), [0, 0])
    }

    func testRankingDropsIdleRowsAndSortsStably() {
        let list = [ProcessUsage(pid: 1, name: "b", cpu: 0.2, memory: 10, gpu: 0, power: 0),
                    ProcessUsage(pid: 2, name: "a", cpu: 0.2, memory: 30, gpu: 0.4, power: 1),
                    ProcessUsage(pid: 3, name: "c", cpu: 0, memory: 20, gpu: 0, power: 0)]
        XCTAssertEqual(ProcessRanking.cpu.top(list).map(\.name), ["a", "b"])
        XCTAssertEqual(ProcessRanking.memory.top(list).map(\.name), ["a", "c", "b"])
        XCTAssertEqual(ProcessRanking.gpu.top(list).map(\.name), ["a"])
        XCTAssertEqual(ProcessRanking.energy.label(list[1]), "1.0 W")
        XCTAssertEqual(ProcessRanking.gpu.label(ProcessUsage(pid: 9, name: "x", cpu: 0, memory: 0, gpu: 0.004, power: 0)), "<1%")
    }
}

final class ColorHistoryTests: XCTestCase {
    let red = RGBA(red: 1, green: 0, blue: 0)
    let blue = RGBA(red: 0, green: 0, blue: 1)

    func testNewestFirstAndPickingAgainMovesToFront() {
        var h = ColorHistory()
        h.add(red); h.add(blue); h.add(red)
        XCTAssertEqual(h.items.map(\.color), [red, blue])
        XCTAssertEqual(h.latest?.string(.hex), red.hexString)
    }

    func testKeepsAtMostThirty() {
        var h = ColorHistory()
        for i in 0..<40 { h.add(RGBA(red: Double(i) / 40, green: 0, blue: 0)) }
        XCTAssertEqual(h.items.count, ColorHistory.maxCount)
    }

    func testRemoveClearAndCodable() throws {
        var h = ColorHistory()
        let p = h.add(red); h.add(blue)
        h.remove(p.id)
        XCTAssertEqual(h.items.map(\.color), [blue])
        let back = try JSONDecoder().decode(ColorHistory.self, from: JSONEncoder().encode(h))
        XCTAssertEqual(back, h)
        h.clear()
        XCTAssertNil(h.latest)
    }

    func testOldSettingsDecodeWithAnEmptyHistory() {
        XCTAssertNil(AppSettings.decode(Data("{}".utf8)).colorHistory.latest)
    }
}
