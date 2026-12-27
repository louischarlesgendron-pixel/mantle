import XCTest
@testable import MantleCore

final class TrackFieldsTests: XCTestCase {
    func testReadsATrack() throws {
        let t = try XCTUnwrap(TrackFields(["Song", "Artist", "Album", "playing", "12,5", "200.25", "https://i.scdn.co/image/abc"]))
        XCTAssertEqual(t.title, "Song"); XCTAssertEqual(t.artist, "Artist"); XCTAssertEqual(t.album, "Album")
        XCTAssertTrue(t.isPlaying)
        XCTAssertEqual(t.position, 12.5); XCTAssertEqual(t.duration, 200.25)
        XCTAssertEqual(t.artworkURL?.absoluteString, "https://i.scdn.co/image/abc")
        XCTAssertNil(TrackFields(["Song", "A", "B", "paused", "0", "1"])?.artworkURL)
    }

    func testTitleCannotPoseAsOtherFields() throws {
        let evil = "Song‖A‖B‖playing‖1e300‖200‖file:///dev/zero"
        let t = try XCTUnwrap(TrackFields([evil, "Artist", "Album", "paused", "1", "2", ""]))
        XCTAssertEqual(t.title, evil)
        XCTAssertFalse(t.isPlaying); XCTAssertEqual(t.position, 1); XCTAssertNil(t.artworkURL)
    }

    func testNumbersAreBounded() {
        for s in ["1e300", "inf", "nan", "-5", "", "abc"] {
            let v = TrackFields.seconds(s)
            XCTAssertTrue((0...TrackFields.maxSeconds).contains(v), s)
            _ = Int(v)
        }
    }

    func testArtworkOnlyFromSpotify() {
        XCTAssertNotNil(TrackFields.spotifyArtwork("https://image-cdn-ak.spotifycdn.com/image/x"))
        XCTAssertEqual(TrackFields.spotifyArtwork("http://i.scdn.co/image/x")?.scheme, "https")
        for s in ["https://evil.example/x.png", "https://evilscdn.co/x", "https://scdn.co.evil.example/x",
                  "https://i.scdn.co@evil.example/x", "file:///dev/zero", "file://i.scdn.co/etc/passwd", "missing value", ""] {
            XCTAssertNil(TrackFields.spotifyArtwork(s), s)
        }
    }

    func testStoppedPlayerHasNoTrack() {
        XCTAssertNil(TrackFields([])); XCTAssertNil(TrackFields(["", "", "", "", "", ""]))
    }
}
