import XCTest
@testable import MantleCore

final class SamplingPlanTests: XCTestCase {
    func testClosedPanelWithNothingToWatchMeasuresNothing() {
        var n = SamplingPlan.Needs()
        n.watchingProcesses = true // a stale Activity page must not keep sampling
        for tick in 0..<60 {
            XCTAssertEqual(SamplingPlan.at(tick: tick, panelVisible: false, refreshEvery: 2, needs: n), .nothing)
        }
    }

    func testVisiblePanelMeasuresEverythingAtTheRefreshRate() {
        var n = SamplingPlan.Needs()
        n.watchingProcesses = true
        let p = SamplingPlan.at(tick: 4, panelVisible: true, refreshEvery: 2, needs: n)
        XCTAssertTrue(p.stats && p.gpu && p.smc && p.processes && p.histories)
        XCTAssertEqual(SamplingPlan.at(tick: 5, panelVisible: true, refreshEvery: 2, needs: n), .nothing)
    }

    func testClosedPanelOnlyFeedsMenuBarAlertsAndFanCurve() {
        var n = SamplingPlan.Needs()
        n.readouts = [.cpu]
        let p = SamplingPlan.at(tick: 2, panelVisible: false, refreshEvery: 2, needs: n)
        XCTAssertTrue(p.stats)
        XCTAssertFalse(p.gpu || p.smc || p.processes || p.histories)

        n = SamplingPlan.Needs()
        n.alertsOn = true
        XCTAssertTrue(SamplingPlan.at(tick: 5, panelVisible: false, refreshEvery: 1, needs: n).stats)
        XCTAssertFalse(SamplingPlan.at(tick: 6, panelVisible: false, refreshEvery: 1, needs: n).stats)

        n = SamplingPlan.Needs()
        n.fanCurve = true
        XCTAssertTrue(SamplingPlan.at(tick: 3, panelVisible: false, refreshEvery: 1, needs: n).smc)
        XCTAssertFalse(SamplingPlan.at(tick: 4, panelVisible: false, refreshEvery: 1, needs: n).stats)
    }
}
