package com.noop.analytics

import android.content.Context
import androidx.room.Room
import com.noop.data.DailyMetric
import com.noop.data.HrSample
import com.noop.data.SleepSession
import com.noop.data.WhoopDatabase
import com.noop.data.WhoopRepository
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * A night whose bedtime the user corrected keeps opening its day cycle when a later pass detects the night
 * with a different start. The edited row then has no detected twin, was folded in as a nap, and the day had
 * no main sleep: its Effort and calories went to the day before. Twin of Swift `EditedNightDayCycleTests`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class EditedNightDayCycleTest {
    private val owner = "oura-ring"
    private val onset1 = 1_755_208_800L - 2 * 3_600L // 2026-08-14 22:00 UTC, the fixture of DayCycleMetCaloriesTest
    private val wake1 = onset1 + 8 * 3_600L
    private val onset2 = onset1 + 86_400L + 1_260L // the corrected bedtime, 22:21
    private val wake2 = onset2 + 38_400L // 09:01
    private val now = wake2 + 10 * 3_600L
    private val day2 = AnalyticsEngine.dayString(wake2, 0L)

    private val db = Room.inMemoryDatabaseBuilder(
        RuntimeEnvironment.getApplication() as Context, WhoopDatabase::class.java,
    ).allowMainThreadQueries().build()
    private val repo = WhoopRepository(db.whoopDao())

    @Before fun seed() = runBlocking {
        repo.insertHr(
            (onset1 until now step 5L).map {
                HrSample(owner, it, if (it < wake1 || (it >= onset2 && it < wake2)) 52 else 95)
            },
        )
        Unit
    }

    @After fun close() = db.close()

    private fun night(start: Long, end: Long) = DayResult(
        daily = DailyMetric(
            deviceId = "$owner-noop", day = AnalyticsEngine.dayString(end, 0L), totalSleepMin = 460.0, restingHr = 50,
        ),
        sleepSessions = listOf(
            DetectedSleep(
                start = start, end = end, efficiency = 0.9,
                stages = listOf(StageSegment(start, end, "light")), restingHR = 50, avgHRV = null,
            ),
        ),
        workouts = emptyList(), recovery = null, strain = null,
    )

    private fun edited(start: Long, adjusted: Long?, end: Long) = SleepSession(
        deviceId = "$owner-noop", startTs = start, endTs = end, userEdited = true, startTsAdjusted = adjusted,
    )

    private fun compute(nights: List<DayResult>, edits: List<SleepSession>) = runBlocking {
        PhysiologicalStepCycleEngine.compute(
            scoredNights = nights, editedRows = edits,
            resolvedScoreOwnerByDay = nights.associate { it.daily.day to owner },
            candidatePriorities = listOf(owner to 0), stepWitnessByDay = emptyMap(), repo = repo,
            tzOffsetSeconds = 0L, habitualMidsleepSec = null, windowStart = onset1 - 86_400L,
            nowSeconds = now, stepTicksPerStep = 1.0, stepsTraceSink = null,
            dayCycleMode = DayCycleMode.SLEEP_ONSET, profile = UserProfile(), maxHROverride = null,
            effortMethod = StrainScorer.Method.EDWARDS,
        )
    }

    @Test
    fun editedNightKeepsItsCycleWhenItsDetectedStartMoved() {
        val first = night(onset1, wake1)
        val control = compute(listOf(first, night(onset2, wake2)), emptyList())
        // First detected at 03:30 and corrected to 22:21; this pass only finds the last 73 minutes.
        val result = compute(
            listOf(first, night(wake2 - 4_379L, wake2)),
            listOf(edited(onset2 + 18_540L, onset2, wake2)),
        )

        assertNotNull(result.cycleStrainByWakeDay[day2])
        assertNotNull(result.cycleCaloriesByWakeDay[day2])
        assertEquals(onset2, result.boundaryOnsetByWakeDay[day2])
        assertEquals(control.boundaryOnsetByWakeDay, result.boundaryOnsetByWakeDay)
        assertEquals(control.cycleStrainByWakeDay, result.cycleStrainByWakeDay)
        assertEquals(control.cycleCaloriesByWakeDay, result.cycleCaloriesByWakeDay)
    }

    @Test
    fun laterBedtimeWinsOverTheEarlierDetectedStart() {
        val result = compute(
            listOf(night(onset1, wake1), night(onset2 - 1_200L, wake2)),
            listOf(edited(onset2 - 3_600L, onset2, wake2)),
        )
        assertEquals(onset2, result.boundaryOnsetByWakeDay[day2])
    }

    @Test
    fun handLoggedEveningNapDoesNotMoveTheCycle() {
        // Ends on the night's own day, just before it: a hand-logged row has no corrected bedtime.
        val result = compute(
            listOf(night(onset2 + 9_000L, wake2)),
            listOf(edited(onset2 + 3_600L, null, onset2 + 7_200L)),
        )
        assertEquals(onset2 + 9_000L, result.boundaryOnsetByWakeDay[day2])
    }
}
