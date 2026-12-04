package com.pv.thingsbook

import com.pv.thingsbook.data.backup.BackupPreferencesDto
import com.pv.thingsbook.domain.model.ScheduleState
import com.pv.thingsbook.domain.model.WhenEndDateMode
import com.pv.thingsbook.domain.model.WhenEndDateReconciler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.ZoneId

class V391WhenEndDateModeTest {

    private val berlinZone: ZoneId = ZoneId.of("Europe/Berlin")

    private fun sodMillis(year: Int, month: Int, day: Int): Long =
        LocalDate.of(year, month, day).atStartOfDay(berlinZone).toInstant().toEpochMilli()

    @Test
    fun `Option 1 CLAMP pushes End Date only when When moves past it and preserves when cleared`() {
        val fri = sodMillis(2026, 12, 4)
        val sat = sodMillis(2026, 12, 5)
        val sun = sodMillis(2026, 12, 6)
        val mon = sodMillis(2026, 12, 7)

        // Fri -> Sun moved to Sat keeps Sun
        assertEquals(
            sun,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = fri,
                oldDeadlineMillis = sun,
                newWhenMillis = sat,
                mode = WhenEndDateMode.CLAMP,
                zone = berlinZone
            )
        )

        // Fri -> Sun moved to Mon pushes End Date to Mon
        assertEquals(
            mon,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = fri,
                oldDeadlineMillis = sun,
                newWhenMillis = mon,
                mode = WhenEndDateMode.CLAMP,
                zone = berlinZone
            )
        )

        // Unscheduled (no When) + End Date Sun moved to Mon pushes End Date to Mon
        assertEquals(
            mon,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = null,
                oldDeadlineMillis = sun,
                newWhenMillis = mon,
                mode = WhenEndDateMode.CLAMP,
                zone = berlinZone
            )
        )

        // Clearing When (Anytime / Someday) preserves End Date
        assertEquals(
            sun,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = fri,
                oldDeadlineMillis = sun,
                newWhenMillis = null,
                mode = WhenEndDateMode.CLAMP,
                zone = berlinZone
            )
        )

        // Task without End Date never invents one
        assertNull(
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = fri,
                oldDeadlineMillis = null,
                newWhenMillis = mon,
                mode = WhenEndDateMode.CLAMP,
                zone = berlinZone
            )
        )
    }

    @Test
    fun `Option 2 PRESERVE_SPAN shifts End Date across calendar days including DST transitions`() {
        val thu = sodMillis(2026, 12, 3)
        val fri = sodMillis(2026, 12, 4)
        val sat = sodMillis(2026, 12, 5)
        val sun = sodMillis(2026, 12, 6)
        val mon = sodMillis(2026, 12, 7)
        val wed = sodMillis(2026, 12, 9)

        // Fri -> Sun (2-day span) moved to Mon (+3 days) shifts End Date to Wed
        assertEquals(
            wed,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = fri,
                oldDeadlineMillis = sun,
                newWhenMillis = mon,
                mode = WhenEndDateMode.PRESERVE_SPAN,
                zone = berlinZone
            )
        )

        // Fri -> Sun moved earlier to Thu (-1 day) shifts End Date to Sat
        assertEquals(
            sat,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = fri,
                oldDeadlineMillis = sun,
                newWhenMillis = thu,
                mode = WhenEndDateMode.PRESERVE_SPAN,
                zone = berlinZone
            )
        )

        // Across March 2026 Europe/Berlin spring-forward DST boundary (2026-03-29 is 23h)
        val dstFri = sodMillis(2026, 3, 27)
        val dstSun = sodMillis(2026, 3, 29)
        val dstMon = sodMillis(2026, 3, 30)
        val dstWed = sodMillis(2026, 4, 1)
        assertEquals(
            dstWed,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = dstFri,
                oldDeadlineMillis = dstSun,
                newWhenMillis = dstMon,
                mode = WhenEndDateMode.PRESERVE_SPAN,
                zone = berlinZone
            )
        )

        // No prior When date + End Date Sun moved to Mon clamps to Mon
        assertEquals(
            mon,
            WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                oldWhenMillis = null,
                oldDeadlineMillis = sun,
                newWhenMillis = mon,
                mode = WhenEndDateMode.PRESERVE_SPAN,
                zone = berlinZone
            )
        )
    }

    @Test
    fun `Symmetric deadline pullback keeps Start less than or equal to End and all 5 locales contain v391 keys`() {
        val friToday = sodMillis(2026, 12, 4)
        val sun = sodMillis(2026, 12, 6)
        val mon = sodMillis(2026, 12, 7)

        val (nextFutureState, nextFutureWhen) = WhenEndDateReconciler.reconcileWhenOnDeadlineChange(
            currentScheduleState = ScheduleState.UPCOMING,
            currentWhenMillis = mon,
            newDeadlineMillis = sun,
            todayMillis = friToday,
            zone = berlinZone
        )
        assertEquals(ScheduleState.UPCOMING, nextFutureState)
        assertEquals(sun, nextFutureWhen)

        val (nextTodayState, nextTodayWhen) = WhenEndDateReconciler.reconcileWhenOnDeadlineChange(
            currentScheduleState = ScheduleState.UPCOMING,
            currentWhenMillis = mon,
            newDeadlineMillis = friToday,
            todayMillis = friToday,
            zone = berlinZone
        )
        assertEquals(ScheduleState.TODAY, nextTodayState)
        assertEquals(friToday, nextTodayWhen)

        val dto = BackupPreferencesDto(whenEndDateMode = WhenEndDateMode.PRESERVE_SPAN.rawValue)
        assertEquals(WhenEndDateMode.PRESERVE_SPAN, WhenEndDateMode.fromRaw(dto.whenEndDateMode))
        assertEquals(WhenEndDateMode.CLAMP, WhenEndDateMode.fromRaw(null))

        val resRoot = sequenceOf(File("src/main/res"), File("app/src/main/res")).first { it.isDirectory }
        val requiredKeys = listOf(
            "v391_when_deadline_mode_title",
            "v391_when_deadline_mode_desc",
            "v391_when_deadline_clamp",
            "v391_when_deadline_preserve_span"
        )
        for (folder in listOf("values", "values-de", "values-fr", "values-it", "values-es")) {
            val xml = File(resRoot, "$folder/strings.xml").readText()
            for (key in requiredKeys) {
                assertTrue("Missing $key in $folder/strings.xml", xml.contains("""name="$key""""))
            }
        }
        assertEquals("3.11.0", BuildConfig.VERSION_NAME)
        assertEquals(148, BuildConfig.VERSION_CODE)
    }
}
