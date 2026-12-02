package com.pv.thingsbook

import com.pv.thingsbook.data.backup.BackupAreaDto
import com.pv.thingsbook.data.backup.BackupPreferencesDto
import com.pv.thingsbook.data.backup.BackupProjectDto
import com.pv.thingsbook.data.backup.BackupTaskDto
import com.pv.thingsbook.data.backup.ThingsBackupCodec
import com.pv.thingsbook.data.backup.ThingsbookBackupPayload
import com.pv.thingsbook.data.local.entity.AreaEntity
import com.pv.thingsbook.data.local.entity.ProjectEntity
import com.pv.thingsbook.data.local.entity.TaskEntity
import com.pv.thingsbook.data.remote.dto.AreaFirestoreDto
import com.pv.thingsbook.data.remote.dto.CloudDeltaBatchPayload
import com.pv.thingsbook.data.remote.dto.ProjectFirestoreDto
import com.pv.thingsbook.data.remote.dto.TaskFirestoreDto
import com.pv.thingsbook.domain.model.Area
import com.pv.thingsbook.domain.model.Project
import com.pv.thingsbook.domain.model.ProjectStatus
import com.pv.thingsbook.domain.model.ScheduleState
import com.pv.thingsbook.domain.model.TaskItem
import com.pv.thingsbook.domain.model.TaskStatus
import com.pv.thingsbook.domain.model.WEEKEND_WORK_OFF
import com.pv.thingsbook.domain.model.allocateTaskWorkloadMinutesByEpochDay
import com.pv.thingsbook.domain.model.computeMultiDayWorkloadForecast
import com.pv.thingsbook.domain.model.effectiveDayWorkMinutes
import com.pv.thingsbook.domain.model.filterWorkCapacityTasks
import com.pv.thingsbook.domain.model.formatDurationCompact
import com.pv.thingsbook.domain.model.formatHoursMinutes
import com.pv.thingsbook.domain.model.isWeekendEpochDay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneOffset

class V370HoursWeekendPrivateTest {

    @Test
    fun `formatHoursMinutes formats 10h and 9h 45m without converting over 8h to days`() {
        assertEquals("0m", formatHoursMinutes(0))
        assertEquals("45m", formatHoursMinutes(45))
        assertEquals("9h 45m", formatHoursMinutes(585))
        assertEquals("10h", formatHoursMinutes(600))
        assertEquals("12h 30m", formatHoursMinutes(750))
        // Multi-day task compact duration retains day notation >480m
        assertEquals("1d 4h", formatDurationCompact(720))
    }

    @Test
    fun `weekend capacity off gives 0m on Sat Sun and rolls multi day Friday task onto Monday`() {
        // 2026-12-04 = Friday = 20791L, Sat = 20792L, Sun = 20793L, Mon = 20794L
        val friday = 20791L
        val saturday = 20792L
        val sunday = 20793L
        val monday = 20794L

        assertFalse(isWeekendEpochDay(friday))
        assertTrue(isWeekendEpochDay(saturday))
        assertTrue(isWeekendEpochDay(sunday))
        assertFalse(isWeekendEpochDay(monday))

        assertEquals(0, effectiveDayWorkMinutes(saturday, 600, WEEKEND_WORK_OFF))
        assertEquals(120, effectiveDayWorkMinutes(saturday, 600, 120))

        val slices = allocateTaskWorkloadMinutesByEpochDay(
            rawTaskMinutes = 720,
            startEpochDay = friday,
            deadlineEpochDay = null,
            dailyUnitMinutes = 480,
            weekendWorkMinutes = WEEKEND_WORK_OFF
        )
        assertEquals(listOf(friday to 480, monday to 240), slices)

        val fridayTask = TaskItem(
            id = "t-fri",
            title = "Deep Architecture Sprint",
            notes = "",
            status = TaskStatus.OPEN,
            scheduleState = ScheduleState.TODAY,
            whenDate = null,
            deadline = null,
            reminderTime = null,
            durationMinutes = 720,
            recurrenceRule = null,
            completedAt = null,
            sortOrder = 1.0,
            projectId = null,
            headingId = null,
            areaId = null,
            createdAt = 1000L,
            updatedAt = 1000L
        )

        val forecast = computeMultiDayWorkloadForecast(
            todayTasks = listOf(fridayTask),
            allOpenTasks = listOf(fridayTask),
            todayCalendarEvents = emptyList(),
            upcomingCalendarEventsByEpochDay = emptyMap(),
            todayEpochDay = friday,
            daysCount = 4,
            workdayStartMinutes = 480, // 08:00
            workdayEndMinutes = 1080,  // 18:00 (10h)
            zoneId = ZoneOffset.UTC,
            weekendWorkMinutes = WEEKEND_WORK_OFF
        )
        assertEquals(4, forecast.size)
        assertEquals(600, forecast[0].totalWorkdayMinutes) // Fri: 10h
        assertEquals(480, forecast[0].plannedTaskMinutes)  // Fri slice: 8h
        assertEquals(0, forecast[1].totalWorkdayMinutes)   // Sat: Rest (0m)
        assertEquals(0, forecast[1].plannedTaskMinutes)
        assertEquals(0, forecast[2].totalWorkdayMinutes)   // Sun: Rest (0m)
        assertEquals(0, forecast[2].plannedTaskMinutes)
        assertEquals(600, forecast[3].totalWorkdayMinutes) // Mon: 10h
        assertEquals(240, forecast[3].plannedTaskMinutes)  // Mon slice: 4h

        // SOMEDAY (Irgendwann) task with a Sunday deadline must NOT add workload to Sunday
        val sundayStartMs = java.time.LocalDate.ofEpochDay(sunday).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
        val somedayWithSundayDeadline = fridayTask.copy(
            id = "t-someday-sun",
            scheduleState = ScheduleState.SOMEDAY,
            whenDate = null,
            deadline = sundayStartMs,
            durationMinutes = 480
        )
        val sunForecast = computeMultiDayWorkloadForecast(
            todayTasks = emptyList(),
            allOpenTasks = listOf(somedayWithSundayDeadline),
            todayCalendarEvents = emptyList(),
            upcomingCalendarEventsByEpochDay = emptyMap(),
            todayEpochDay = sunday,
            daysCount = 2,
            workdayStartMinutes = 480,
            workdayEndMinutes = 1080,
            zoneId = ZoneOffset.UTC,
            weekendWorkMinutes = 120
        )
        assertEquals(0, sunForecast[0].plannedTaskMinutes)
        assertFalse(sunForecast[0].isOverloaded)
    }

    @Test
    fun `filterWorkCapacityTasks excludes private tasks, private projects, and private areas`() {
        val privArea = Area(id = "a-priv", title = "Privat", sortOrder = 1.0, isPrivate = true, createdAt = 1L, updatedAt = 1L)
        val workArea = Area(id = "a-work", title = "Arbeit", sortOrder = 2.0, isPrivate = false, createdAt = 1L, updatedAt = 1L)

        val workProj = Project(
            id = "p-work",
            areaId = workArea.id,
            title = "Q4 Roadmap",
            notes = "",
            status = ProjectStatus.ACTIVE,
            scheduleState = ScheduleState.ANYTIME,
            whenDate = null,
            deadline = null,
            completedAt = null,
            sortOrder = 1.0,
            tagIds = emptyList(),
            isPrivate = false,
            createdAt = 1L,
            updatedAt = 1L
        )
        val privProj = workProj.copy(id = "p-priv", title = "Side Quest", isPrivate = true)
        val inheritedPrivProj = workProj.copy(id = "p-home", areaId = privArea.id, title = "Home Renovation", isPrivate = false)

        val areasById = mapOf(privArea.id to privArea, workArea.id to workArea)
        val projectsById = mapOf(
            workProj.id to workProj,
            privProj.id to privProj,
            inheritedPrivProj.id to inheritedPrivProj
        )

        fun makeTask(id: String, projectId: String?, areaId: String? = null, isPrivate: Boolean = false) = TaskItem(
            id = id,
            title = id,
            notes = "",
            status = TaskStatus.OPEN,
            scheduleState = ScheduleState.TODAY,
            whenDate = null,
            deadline = null,
            reminderTime = null,
            durationMinutes = 60,
            recurrenceRule = null,
            completedAt = null,
            sortOrder = 1.0,
            projectId = projectId,
            headingId = null,
            areaId = areaId,
            isPrivate = isPrivate,
            createdAt = 1L,
            updatedAt = 1L
        )

        val tWork = makeTask("t-work", workProj.id)
        val tDirectPriv = makeTask("t-direct-priv", workProj.id, isPrivate = true)
        val tInPrivProj = makeTask("t-in-priv-proj", privProj.id)
        val tInPrivAreaProj = makeTask("t-in-priv-area-proj", inheritedPrivProj.id)
        val tDirectPrivArea = makeTask("t-direct-priv-area", null, areaId = privArea.id)

        val filtered = filterWorkCapacityTasks(
            tasks = listOf(tWork, tDirectPriv, tInPrivProj, tInPrivAreaProj, tDirectPrivArea),
            projectsById = projectsById,
            areasById = areasById
        )
        assertEquals(listOf("t-work"), filtered.map { it.id })
    }

    @Test
    fun `Firestore DTOs, CloudDeltaBatchPayload omittedPrivateField, and ThingsBackupCodec roundtrip isPrivate and weekendWorkMinutes`() {
        val areaEntity = AreaEntity(id = "a1", title = "Privat", sortOrder = 1.0, isPrivate = true, createdAt = 10L, updatedAt = 20L)
        val projEntity = ProjectEntity(
            id = "p1", areaId = "a1", title = "Secret", notes = "",
            status = ProjectStatus.ACTIVE, scheduleState = ScheduleState.ANYTIME, whenDate = null, deadline = null,
            completedAt = null, sortOrder = 1.0, isPrivate = true, createdAt = 10L, updatedAt = 20L
        )
        val taskEntity = TaskEntity(
            id = "t1", title = "Private Todo", notes = "", status = TaskStatus.OPEN, scheduleState = ScheduleState.TODAY,
            whenDate = null, deadline = null, reminderTime = null, completedAt = null,
            sortOrder = 1.0, projectId = "p1", headingId = null, areaId = null,
            isPrivate = true, createdAt = 10L, updatedAt = 20L
        )

        assertTrue(AreaFirestoreDto.fromEntity(areaEntity).toFirestoreMap()["isPrivate"] == true)
        assertTrue(ProjectFirestoreDto.fromEntity(projEntity).toFirestoreMap()["isPrivate"] == true)
        assertTrue(TaskFirestoreDto.fromEntity(taskEntity).toFirestoreMap()["isPrivate"] == true)

        // Legacy ntfy JSON omitting isPrivate marks omittedPrivateField = true
        val legacyJson = """
            {
              "userId": "u1",
              "deviceId": "d1",
              "batchTimestamp": 100,
              "areas": [{"id": "a1", "title": "Privat", "updatedAt": 30}],
              "projects": [{"id": "p1", "title": "Secret", "updatedAt": 30}],
              "tasks": [{"id": "t1", "title": "Private Todo", "updatedAt": 30}]
            }
        """.trimIndent()
        val decodedBatch = CloudDeltaBatchPayload.decodeWithHints(legacyJson)
        assertTrue(decodedBatch.areas.single().omittedPrivateField)
        assertTrue(decodedBatch.projects.single().omittedPrivateField)
        assertTrue(decodedBatch.tasks.single().omittedPrivateField)

        // Backup round-trip
        val payload = ThingsbookBackupPayload(
            createdAt = 1000L,
            appVersionName = "3.7.0",
            areas = listOf(BackupAreaDto(id = "a1", title = "Privat", isPrivate = true)),
            projects = listOf(BackupProjectDto(id = "p1", title = "Secret", isPrivate = true)),
            tasks = listOf(BackupTaskDto(id = "t1", title = "Private Todo", isPrivate = true)),
            preferences = BackupPreferencesDto(weekendWorkMinutes = 240)
        )
        val raw = ThingsBackupCodec.encodeBackup(payload, password = null, appVersionName = "3.7.0", appVersionCode = 137)
        val restored = ThingsBackupCodec.decodeBackup(raw, password = null)
        assertEquals(240, restored.preferences.weekendWorkMinutes)
        assertTrue(restored.areas.single().isPrivate)
        assertTrue(restored.projects.single().isPrivate)
        assertTrue(restored.tasks.single().isPrivate)

        // Verify all 5 Android strings.xml files include the v37_* keys
        val resRoot = sequenceOf(File("src/main/res"), File("app/src/main/res")).first { it.isDirectory }
        for (folder in listOf("values", "values-de", "values-fr", "values-it", "values-es")) {
            val xml = File(resRoot, "$folder/strings.xml").readText()
            assertTrue("Missing v37_weekend_capacity_label in $folder", xml.contains("name=\"v37_weekend_capacity_label\""))
            assertTrue("Missing v37_private_badge in $folder", xml.contains("name=\"v37_private_badge\""))
            assertTrue("Missing v37_private_areas_label in $folder", xml.contains("name=\"v37_private_areas_label\""))
        }
    }
}
