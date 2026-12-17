import XCTest
@testable import MantleCore

final class NetworkToolsTests: XCTestCase {
    func testParsesNetworkQualityJSON() throws {
        // Shape of `networkQuality -c` on macOS 14/15.
        let json = #"{"base_rtt":18.4,"dl_flows":12,"dl_throughput":412345678,"interface_name":"en0","responsiveness":1430.2,"ul_flows":12,"ul_throughput":38500000}"#
        let r = try XCTUnwrap(SpeedTestResult.parse(Data(json.utf8)))
        XCTAssertEqual(r.download, 412_345_678)
        XCTAssertEqual(r.upload, 38_500_000)
        XCTAssertEqual(r.idleLatency, 18.4)
        XCTAssertEqual(r.interface, "en0")
        XCTAssertEqual(r.responsivenessRating, "High")
    }

    func testParsesNewerKeysAndRejectsFailures() {
        let newer = #"{"dl_throughput":"95000000","ul_throughput":1000000,"dl_responsiveness":450}"#
        let r = SpeedTestResult.parse(Data(newer.utf8))
        XCTAssertEqual(r?.download, 95_000_000)
        XCTAssertEqual(r?.responsivenessRating, "Medium")
        XCTAssertNil(r?.idleLatency)
        XCTAssertNil(SpeedTestResult.parse(Data(#"{"error_code":-1}"#.utf8)))
        XCTAssertNil(SpeedTestResult.parse(Data("garbage".utf8)))
        XCTAssertNil(SpeedTestResult.parse(Data(#"{"dl_throughput":0}"#.utf8)))
    }

    func testFormatsSpeeds() {
        XCTAssertEqual(SpeedTestResult.format(bitsPerSecond: 1_234_000_000), "1.2 Gbps")
        XCTAssertEqual(SpeedTestResult.format(bitsPerSecond: 412_345_678), "412 Mbps")
        XCTAssertEqual(SpeedTestResult.format(bitsPerSecond: 38_500_000), "38.5 Mbps")
        XCTAssertEqual(SpeedTestResult.format(bitsPerSecond: 640_000), "640 kbps")
    }

    func testEjectOnlyTouchesExternalAndImages() {
        typealias V = EjectPlanner.Volume
        let vols = [
            V(path: "/", name: "Macintosh HD", isEjectable: false, isRemovable: false, isInternal: true),
            V(path: "/System/Volumes/Data", name: "Data", isEjectable: false, isRemovable: false, isInternal: true),
            V(path: "/Volumes/Backup", name: "Backup", isEjectable: true, isRemovable: false, isInternal: false),
            V(path: "/Volumes/SD", name: "SD", isEjectable: false, isRemovable: true, isInternal: true),
            V(path: "/Volumes/Second", name: "Second", isEjectable: false, isRemovable: false, isInternal: true),
            V(path: "/private/var/x", name: "x", isEjectable: true, isRemovable: true, isInternal: false),
        ]
        XCTAssertEqual(EjectPlanner.ejectable(vols).map(\.name), ["Backup", "SD"])
    }

    func testEjectSummary() {
        XCTAssertEqual(EjectPlanner.summary(ejected: [], failed: []).title, "No disks to eject")
        XCTAssertEqual(EjectPlanner.summary(ejected: ["Backup"], failed: []).title, "Ejected “Backup”")
        let mixed = EjectPlanner.summary(ejected: ["A", "B"], failed: ["C"])
        XCTAssertEqual(mixed.title, "Ejected 2 disks")
        XCTAssertEqual(mixed.detail, "In use: C")
        XCTAssertEqual(EjectPlanner.summary(ejected: [], failed: ["C"]).title, "Couldn't eject")
    }
}
