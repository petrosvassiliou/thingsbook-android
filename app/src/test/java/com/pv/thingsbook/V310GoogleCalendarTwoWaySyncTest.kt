package com.pv.thingsbook

import com.pv.thingsbook.data.remote.GoogleCalendarCompletedAction
import com.pv.thingsbook.data.remote.GoogleCalendarConfigEnvelope
import com.pv.thingsbook.data.remote.GoogleCalendarRemoteEvent
import com.pv.thingsbook.data.remote.GoogleCalendarService
import com.pv.thingsbook.domain.model.ScheduleState
import com.pv.thingsbook.domain.model.TaskItem
import com.pv.thingsbook.domain.model.TaskStatus
import com.pv.thingsbook.domain.model.WhenEndDateMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.ZoneId

class V310GoogleCalendarTwoWaySyncTest {

    private val berlinZone: ZoneId = ZoneId.of("Europe/Berlin")

    private fun sodMillis(year: Int, month: Int, day: Int): Long =
        LocalDate.of(year, month, day).atStartOfDay(berlinZone).toInstant().toEpochMilli()

    private fun makeTask(
        id: String,
        title: String,
        notes: String = "",
        status: TaskStatus = TaskStatus.OPEN,
        scheduleState: ScheduleState = ScheduleState.TODAY,
        whenDate: Long? = null,
        deadline: Long? = null,
        scheduledStartMinutes: Int? = null,
        durationMinutes: Int? = null,
        updatedAt: Long = 2_000L
    ): TaskItem = TaskItem(
        id = id,
        title = title,
        notes = notes,
        status = status,
        scheduleState = scheduleState,
        whenDate = whenDate,
        deadline = deadline,
        reminderTime = null,
        scheduledStartMinutes = scheduledStartMinutes,
        durationMinutes = durationMinutes,
        completedAt = null,
        projectId = null,
        headingId = null,
        areaId = null,
        recurrenceRule = null,
        sortOrder = 100.0,
        createdAt = 1_000L,
        updatedAt = updatedAt
    )

    @Test
    fun `deterministicEventId uses valid 42-char base32hex and echo suppression matches Thingsbook calendar`() {
        val evId = GoogleCalendarService.deterministicEventId("task-today-002")
        assertEquals(42, evId.length)
        assertTrue(evId.startsWith("tb"))
        assertTrue(evId.all { it in '0'..'9' || it in 'a'..'v' })

        assertTrue(GoogleCalendarService.isManagedThingsbookCalendarTitle("Thingsbook"))
        assertTrue(GoogleCalendarService.isManagedThingsbookCalendarTitle("  THINGSBOOK "))
        assertFalse(GoogleCalendarService.isManagedThingsbookCalendarTitle("Work Calendar"))
    }

    @Test
    fun `buildDesiredEventPayload formats timed timeblocks, multi-day spans, deadlines, and completed modes`() {
        val fri = sodMillis(2026, 12, 4)
        val sun = sodMillis(2026, 12, 6)
        val cfg = GoogleCalendarConfigEnvelope(refreshToken = "rt-token", accountEmail = "user@example.com")

        val timedTask = makeTask(
            id = "task-timed-1",
            title = "Architecture Deep Work",
            notes = "Review API spec",
            status = TaskStatus.OPEN,
            scheduleState = ScheduleState.TODAY,
            whenDate = fri,
            deadline = sun,
            scheduledStartMinutes = 14 * 60 + 30,
            durationMinutes = 60,
            updatedAt = 2_000L
        )
        val timedDesired = GoogleCalendarService.buildDesiredEventPayload(timedTask, cfg, fri, berlinZone)
        assertNotNull(timedDesired)
        assertFalse(timedDesired!!.isAllDay)
        assertEquals("TIMED|2026-12-04|870|60", timedDesired.scheduleFingerprint)
        assertTrue(timedDesired.descriptionText.contains("thingsbook://task/task-timed-1"))

        val spanTask = makeTask(
            id = "task-span-1",
            title = "Weekend Sprint",
            status = TaskStatus.OPEN,
            scheduleState = ScheduleState.TODAY,
            whenDate = fri,
            deadline = sun,
            updatedAt = 2_000L
        )
        val spanDesired = GoogleCalendarService.buildDesiredEventPayload(spanTask, cfg, fri, berlinZone)
        assertNotNull(spanDesired)
        assertTrue(spanDesired!!.isAllDay)
        assertEquals("2026-12-04", spanDesired.startDateYmd)
        assertEquals("2026-12-07", spanDesired.endExclusiveDateYmd)

        // Completed task: REMOVE omits event; MARK_DONE prefixes checkmark
        val completedTask = spanTask.copy(status = TaskStatus.COMPLETED)
        assertNull(GoogleCalendarService.buildDesiredEventPayload(completedTask, cfg, fri, berlinZone))
        val markDoneCfg = cfg.copy(completedTaskAction = GoogleCalendarCompletedAction.MARK_DONE)
        val doneDesired = GoogleCalendarService.buildDesiredEventPayload(completedTask, markDoneCfg, fri, berlinZone)
        assertNotNull(doneDesired)
        assertEquals("✓ Weekend Sprint", doneDesired!!.summary)
    }

    @Test
    fun `computePullUpdateIfChangedInCalendar pulls moved timed and multi-day events while respecting newer local edits`() {
        val fri = sodMillis(2026, 12, 4)
        val sun = sodMillis(2026, 12, 6)
        val mon = sodMillis(2026, 12, 7)
        val wed = sodMillis(2026, 12, 9)
        val cfg = GoogleCalendarConfigEnvelope(refreshToken = "rt-token")

        val localTask = makeTask(
            id = "task-timed-1",
            title = "Architecture Deep Work",
            status = TaskStatus.OPEN,
            scheduleState = ScheduleState.TODAY,
            whenDate = fri,
            deadline = sun,
            scheduledStartMinutes = 870,
            durationMinutes = 60,
            updatedAt = 2_000L
        )

        val movedStartMs = LocalDate.of(2026, 12, 7).atTime(10, 0).atZone(berlinZone).toInstant().toEpochMilli()
        val movedEndMs = movedStartMs + 90 * 60_000L
        val remoteMoved = GoogleCalendarRemoteEvent(
            eventId = GoogleCalendarService.deterministicEventId(localTask.id),
            status = "confirmed",
            taskId = localTask.id,
            kind = "TIMED",
            summary = localTask.title,
            isAllDay = false,
            startDateYmd = null,
            endExclusiveDateYmd = null,
            startEpochMillis = movedStartMs,
            endEpochMillis = movedEndMs,
            pushedFingerprint = "TIMED|2026-12-04|870|60",
            syncSignature = "sig1",
            pushedTaskUpdatedAt = 2_000L,
            remoteUpdatedMillis = 5_000L
        )

        // PRESERVE_SPAN shifts Fri->Sun (2-day span) to Mon->Wed!
        val pulledSpan = GoogleCalendarService.computePullUpdateIfChangedInCalendar(
            remoteEvent = remoteMoved,
            localTask = localTask,
            config = cfg,
            whenEndDateMode = WhenEndDateMode.PRESERVE_SPAN,
            todayMillis = fri,
            nowMillis = 6_000L,
            zone = berlinZone
        )
        assertNotNull(pulledSpan)
        assertEquals(ScheduleState.UPCOMING, pulledSpan!!.nextScheduleState)
        assertEquals(mon, pulledSpan.nextWhenMillis)
        assertEquals(wed, pulledSpan.nextDeadlineMillis)
        assertEquals(600, pulledSpan.nextScheduledStartMinutes)
        assertEquals(90, pulledSpan.nextDurationMinutes)

        // Newer local task edit takes precedence over stale remote calendar event
        assertNull(
            GoogleCalendarService.computePullUpdateIfChangedInCalendar(
                remoteEvent = remoteMoved,
                localTask = localTask.copy(updatedAt = 9_999L),
                config = cfg,
                whenEndDateMode = WhenEndDateMode.CLAMP,
                todayMillis = fri,
                nowMillis = 10_000L,
                zone = berlinZone
            )
        )
    }

    @Test
    fun `all 5 localized strings_xml files contain all v310_gcal keys and BuildConfig is 3_10_0 Build 145`() {
        val resRoot = sequenceOf(File("src/main/res"), File("app/src/main/res")).first { it.isDirectory }
        val requiredKeys = listOf(
            "v310_gcal_title",
            "v310_gcal_desc",
            "v310_gcal_connect_btn",
            "v310_gcal_disconnect_btn",
            "v310_gcal_sync_now_btn",
            "v310_gcal_status_connected",
            "v310_gcal_status_disconnected",
            "v310_gcal_connected_toast",
            "v310_gcal_disconnected_toast",
            "v310_gcal_synced_toast",
            "v310_gcal_opt_timeblocks",
            "v310_gcal_opt_allday",
            "v310_gcal_opt_deadlines",
            "v310_gcal_opt_twoway",
            "v310_gcal_completed_label",
            "v310_gcal_completed_remove",
            "v310_gcal_completed_mark"
        )
        for (folder in listOf("values", "values-de", "values-fr", "values-it", "values-es")) {
            val xml = File(resRoot, "$folder/strings.xml").readText()
            for (key in requiredKeys) {
                assertTrue("Missing $key in $folder/strings.xml", xml.contains("""name="$key""""))
            }
        }
        assertEquals("3.11.0", BuildConfig.VERSION_NAME)
        assertEquals(148, BuildConfig.VERSION_CODE)

        // v3.10.2 Energy Efficiency Scheduling Policies
        assertEquals(
            180_000L,
            com.pv.thingsbook.data.repository.SyncRepository.computeForegroundSafetyPollIntervalMs(isLiveFirebase = true)
        )
        assertEquals(
            20_000L,
            com.pv.thingsbook.data.repository.SyncRepository.computeForegroundSafetyPollIntervalMs(isLiveFirebase = false)
        )
        val noonMs = LocalDate.of(2026, 12, 4).atTime(12, 0).atZone(berlinZone).toInstant().toEpochMilli()
        assertEquals(
            3_600_000L,
            com.pv.thingsbook.ui.viewmodel.ThingsbookViewModel.computeNextRolloverSleepMs(noonMs, berlinZone)
        )
        val fiveSecsBeforeMidnight = LocalDate.of(2026, 12, 4).atTime(23, 59, 55).atZone(berlinZone).toInstant().toEpochMilli()
        assertEquals(
            5_050L,
            com.pv.thingsbook.ui.viewmodel.ThingsbookViewModel.computeNextRolloverSleepMs(fiveSecsBeforeMidnight, berlinZone)
        )
    }
}
