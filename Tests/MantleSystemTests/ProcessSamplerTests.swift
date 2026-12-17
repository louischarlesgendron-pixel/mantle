import XCTest
@testable import MantleSystem
import MantleCore

final class ProcessSamplerTests: XCTestCase {
    func testParsesGPUClientCreator() {
        XCTAssertEqual(ProcessSampler.parsePID("pid 480, WindowServer"), 480)
        XCTAssertNil(ProcessSampler.parsePID("kernel"))
    }

    func testSnapshotIncludesThisProcessWithRealNumbers() {
        let me = getpid()
        // Burn a little CPU so the second sample moves.
        let first = ProcessSampler.snapshot()
        var x = 0.0
        for i in 0..<3_000_000 { x += sin(Double(i)) }
        XCTAssertNotEqual(x, 42)
        let second = ProcessSampler.snapshot()
        guard let a = first.first(where: { $0.pid == me }), let b = second.first(where: { $0.pid == me }) else {
            return XCTFail("this test process should be listed")
        }
        XCTAssertGreaterThan(b.memory, 1_000_000)
        XCTAssertGreaterThan(b.cpuTime, a.cpuTime)
        XCTAssertGreaterThan(second.count, 20, "a Mac runs many processes")
    }

    func testGPUUtilizationIsAFraction() {
        if let u = ProcessSampler.gpuUtilization() { XCTAssert((0...1).contains(u)) }
    }
}
