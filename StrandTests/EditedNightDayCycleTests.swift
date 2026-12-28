import XCTest
import StrandAnalytics
import WhoopStore
import WhoopProtocol
@testable import Strand

/// A night whose bedtime the user corrected keeps opening its day cycle when a later pass detects the night
/// with a different start. The edited row then has no detected twin, was folded in as a nap, and the day had
/// no main sleep: its Effort and calories went to the day before. Twin of Android `EditedNightDayCycleTest`.
@MainActor
final class EditedNightDayCycleTests: XCTestCase {
    private let owner = "oura-ring"
    private let onset1 = 1_755_208_800 - 2 * 3_600      // 2026-08-14 22:00 UTC, the fixture of DayCycleRecoveryTests
    private var wake1: Int { onset1 + 8 * 3_600 }
    private var onset2: Int { onset1 + 86_400 + 1_260 } // the corrected bedtime, 22:21
    private var wake2: Int { onset2 + 38_400 }          // 09:01
    private var now: Int { wake2 + 10 * 3_600 }

    private func seededStore() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: owner, mac: nil, name: "Oura")
        let hr = stride(from: onset1, to: now, by: 5).map { ts in
            HRSample(ts: ts, bpm: ts < wake1 || (ts >= onset2 && ts < wake2) ? 52 : 95)
        }
        try await store.insert(Streams(hr: hr), deviceId: owner)
        return store
    }

    private func night(_ blocks: [(start: Int, end: Int)]) -> DayCycleIntelligenceIntegration.Night {
        let day = AnalyticsEngine.dayString(blocks.map(\.end).max()!, offsetSec: 0)
        let daily = DailyMetric(
            day: day, totalSleepMin: 460, efficiency: 0.9, deepMin: 80, remMin: 90, lightMin: 290,
            disturbances: 3, restingHr: 50, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil,
            steps: nil, activeKcalEst: nil, skinTempC: nil, sleepHrOnly: nil)
        let sleeps = blocks.map { CachedSleepSession(startTs: $0.start, endTs: $0.end, efficiency: 0.9, restingHr: 50,
                                                     avgHrv: nil, stagesJSON: nil, deviceId: owner) }
        return .init(daily: daily, sleeps: sleeps, workouts: [], owner: owner)
    }

    private func compute(_ store: WhoopStore, nights: [DayCycleIntelligenceIntegration.Night],
                         edits: [CachedSleepSession]) async -> DayCycleIntelligenceIntegration.Result {
        await DayCycleIntelligenceIntegration.compute(
            nights: nights, editedRows: edits, store: store,
            candidates: [(owner: owner, priority: 0)], physiologyOwners: [owner], workouts: [],
            windowStart: onset1 - 86_400, now: now, offsetSec: 0, habitualMidsleepSec: nil,
            ticksPerStep: 1, mode: .sleepOnset, cache: DayCycleIntelligenceIntegration.Cache(),
            profile: UserProfile(), maxHROverride: nil, effortMethod: .edwards,
            recoveryReader: .init(sleepSessions: { _, _, _ in [] }, markers: { _, _, _ in [] }))
    }

    private func edited(start: Int, adjusted: Int?, end: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                           stagesJSON: nil, userEdited: true, startTsAdjusted: adjusted, deviceId: owner)
    }

    func testEditedNightKeepsItsCycleWhenItsDetectedStartMoved() async throws {
        let store = try await seededStore()
        let first = night([(onset1, wake1)])
        let control = await compute(store, nights: [first, night([(onset2, wake2)])], edits: [])
        // First detected at 03:30 and corrected to 22:21; this pass only finds the last 73 minutes.
        let result = await compute(store, nights: [first, night([(wake2 - 4_379, wake2)])],
                                   edits: [edited(start: onset2 + 18_540, adjusted: onset2, end: wake2)])

        let day2 = AnalyticsEngine.dayString(wake2, offsetSec: 0)
        XCTAssertEqual(result.onsetByWakeDay[day2], onset2)
        XCTAssertNotNil(result.strainByWakeDay[day2])
        XCTAssertNotNil(result.caloriesByWakeDay[day2])
        XCTAssertEqual(result.onsetByWakeDay, control.onsetByWakeDay)
        XCTAssertEqual(result.strainByWakeDay, control.strainByWakeDay)
        XCTAssertEqual(result.caloriesByWakeDay, control.caloriesByWakeDay)
    }

    func testLaterBedtimeWinsOverTheEarlierDetectedStart() async throws {
        let store = try await seededStore()
        let result = await compute(store, nights: [night([(onset1, wake1)]), night([(onset2 - 1_200, wake2)])],
                                   edits: [edited(start: onset2 - 3_600, adjusted: onset2, end: wake2)])
        XCTAssertEqual(result.onsetByWakeDay[AnalyticsEngine.dayString(wake2, offsetSec: 0)], onset2)
    }

    func testHandLoggedEveningNapDoesNotMoveTheCycle() async throws {
        let store = try await seededStore()
        // Ends on the night's own day, just before it: a hand-logged row has no corrected bedtime.
        let result = await compute(store, nights: [night([(onset2 + 9_000, wake2)])],
                                   edits: [edited(start: onset2 + 3_600, adjusted: nil, end: onset2 + 7_200)])
        XCTAssertEqual(result.onsetByWakeDay[AnalyticsEngine.dayString(wake2, offsetSec: 0)], onset2 + 9_000)
    }
}
