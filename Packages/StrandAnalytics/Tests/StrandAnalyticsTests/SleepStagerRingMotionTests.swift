import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

/// Ring motion as a wake signal on nights with no gravity stream.
final class SleepStagerRingMotionTests: XCTestCase {
    private let bed = 1_790_000_010 / 30 * 30
    private var wake: Int { bed + 7 * 3600 }
    /// Restless hour in the middle of the night, seconds after `bed`.
    private let busy = (3 * 3600)..<(4 * 3600)

    private var hr: [HRSample] {
        stride(from: 0, to: 7 * 3600, by: 5).map { HRSample(ts: bed + $0, bpm: 55 + ($0 / 600) % 3 + (busy.contains($0) ? 6 : 0)) }
    }
    private var motion: [RingMotion] {
        stride(from: busy.lowerBound, to: busy.upperBound, by: 30).map { RingMotion(ts: bed + $0, seconds: 20) }
    }
    private func wakeMinutes(_ s: [StageSegment]) -> Int {
        s.filter { $0.stage == "wake" }.reduce(0) { $0 + $1.end - $1.start } / 60
    }
    private func night(_ m: [RingMotion]) throws -> SleepSession {
        try XCTUnwrap(SleepStager.bedWindowSessions(day: "2026-09-21", windows: [.init(start: bed, end: wake)],
                                                    hr: hr, rr: [], resp: [], motion: m).first)
    }

    func testARestlessHourIsWakeOnlyWithMotion() throws {
        XCTAssertEqual(wakeMinutes(try night([]).stages), 0)
        let s = try night(motion)
        XCTAssertEqual(Double(wakeMinutes(s.stages)), 60, accuracy: 15)
        XCTAssertEqual(s.start, bed); XCTAssertEqual(s.end, wake)
        let mid = s.stages.first { $0.start <= bed + 3 * 3600 + 1800 && $0.end > bed + 3 * 3600 + 1800 }
        XCTAssertEqual(mid?.stage, "wake")
    }

    func testABriefMoveIsNotWake() throws {
        XCTAssertEqual(wakeMinutes(try night([RingMotion(ts: bed + 2 * 3600, seconds: 6)]).stages), 0)
    }

    func testMotionOrderDoesNotMatterAndMotionIsPartOfTheCacheKey() throws {
        let a = try night(motion).stages
        XCTAssertEqual(a, try night(motion.reversed()).stages)
        XCTAssertNotEqual(a, try night([]).stages)
    }

    func testRaisedHeartRateInAStillBodyIsNotWake() {
        let spans = [(start: bed, end: bed + 3600)]
        XCTAssertEqual(SleepStager.movedSpans(spans, motion: []).map(\.end), [bed + 3600])
        XCTAssertTrue(SleepStager.movedSpans(spans, motion: [RingMotion(ts: bed + 9000, seconds: 9)]).isEmpty)
        let kept = SleepStager.movedSpans(spans, motion: [RingMotion(ts: bed + 1800, seconds: 9)])
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept[0].end - kept[0].start, 15 * 30)
    }

    func testOnlyTheRingsMotionEventsAreRead() {
        let events = [
            WhoopEvent(ts: 100, kind: OuraStreamMapping.motionEventKind, payload: ["motion_seconds": .int(12)]),
            WhoopEvent(ts: 130, kind: OuraStreamMapping.motionEventKind, payload: ["orientation": .int(3)]),
            WhoopEvent(ts: 160, kind: OuraStreamMapping.bedWindowEventKind, payload: ["motion_seconds": .int(9)]),
        ]
        XCTAssertEqual(SleepStager.ringMotion(events: events), [RingMotion(ts: 100, seconds: 12)])
    }
}
