package com.pv.thingsbook

import com.pv.thingsbook.data.remote.GoogleTasksConfigEnvelope
import com.pv.thingsbook.data.remote.GoogleTasksPostImportAction
import com.pv.thingsbook.data.remote.GoogleTasksService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.ZoneId

class V380GoogleTasksTest {

    @Test
    fun `parseCandidatesFromTasksJson maps subtasks to checklist, Gmail links to markdown notes, and due to deadline`() {
        val zone = ZoneId.of("Europe/Berlin")
        val rawJson = """
            {
              "kind": "tasks#tasks",
              "items": [
                {
                  "id": "gtask-parent-1",
                  "title": "Review Q4 Architecture Contract",
                  "notes": "Check section 4 SLA terms",
                  "status": "needsAction",
                  "due": "2026-12-15T00:00:00.000Z",
                  "position": "00000000000000000001",
                  "links": [
                    {
                      "type": "email",
                      "description": "Re: Q4 Architecture Contract",
                      "link": "https://mail.google.com/mail/u/0/#inbox/193a8f12b"
                    }
                  ]
                },
                {
                  "id": "gtask-sub-1",
                  "parent": "gtask-parent-1",
                  "title": "Verify GDPR DPA annex",
                  "status": "needsAction",
                  "position": "00000000000000000001"
                },
                {
                  "id": "gtask-sub-2",
                  "parent": "gtask-parent-1",
                  "title": "Sign PDF and reply",
                  "status": "needsAction",
                  "position": "00000000000000000002"
                },
                {
                  "id": "gtask-completed-ignore",
                  "title": "Already finished",
                  "status": "completed",
                  "position": "00000000000000000003"
                },
                {
                  "id": "gtask-already-imported",
                  "title": "Should be deduplicated",
                  "status": "needsAction",
                  "position": "00000000000000000004"
                }
              ]
            }
        """.trimIndent()

        val candidates = GoogleTasksService.parseCandidatesFromTasksJson(
            rawJson = rawJson,
            taskListId = "list-work",
            excludedIds = setOf("gtask-already-imported"),
            zoneId = zone
        )

        assertEquals(1, candidates.size)
        val first = candidates.single()
        assertEquals("gtask-parent-1", first.id)
        assertEquals("list-work", first.taskListId)
        assertEquals("Review Q4 Architecture Contract", first.title)
        assertEquals(listOf("Verify GDPR DPA annex", "Sign PDF and reply"), first.subtaskTitles)
        assertEquals(listOf("gtask-sub-1", "gtask-sub-2"), first.subtaskIds)
        assertTrue(first.hasEmailLink)
        assertTrue(first.composedMarkdownNotes.contains("Check section 4 SLA terms"))
        assertTrue(
            first.composedMarkdownNotes.contains(
                "[✉️ Re: Q4 Architecture Contract](https://mail.google.com/mail/u/0/#inbox/193a8f12b)"
            )
        )

        val expectedDueMillis = LocalDate.of(2026, 12, 15).atStartOfDay(zone).toInstant().toEpochMilli()
        assertEquals(expectedDueMillis, first.dueEpochMillis)
    }

    @Test
    fun `GoogleTasksConfigEnvelope merges deduplicated imported and dismissed sets across devices with LWW settings`() {
        val local = GoogleTasksConfigEnvelope(
            clientId = "cid-1",
            refreshToken = "rt-old",
            selectedListId = "@default",
            autoImportToInbox = false,
            postImportAction = GoogleTasksPostImportAction.COMPLETE,
            importedTaskIds = listOf("a", "b"),
            dismissedTaskIds = listOf("x"),
            updatedAt = 1_000L
        )
        val remote = GoogleTasksConfigEnvelope(
            clientId = "cid-1",
            refreshToken = "rt-new",
            selectedListId = "list-work",
            autoImportToInbox = true,
            postImportAction = GoogleTasksPostImportAction.DELETE,
            importedTaskIds = listOf("b", "c"),
            dismissedTaskIds = listOf("y"),
            updatedAt = 2_000L
        )

        val merged = local.mergedWith(remote)
        assertTrue(merged.isConnected)
        assertEquals("rt-new", merged.refreshToken)
        assertEquals("list-work", merged.selectedListId)
        assertTrue(merged.autoImportToInbox)
        assertEquals(GoogleTasksPostImportAction.DELETE, merged.postImportAction)
        assertEquals(listOf("a", "b", "c"), merged.importedTaskIds)
        assertEquals(listOf("x", "y"), merged.dismissedTaskIds)

        val (verifier, challenge) = GoogleTasksService.generatePKCEPair()
        assertTrue(verifier.isNotBlank())
        assertTrue(challenge.isNotBlank())
        assertNotEquals(verifier, challenge)
        assertEquals(
            "116792699915-lml3ku71k6trif91v2joccbct0see2s0.apps.googleusercontent.com",
            GoogleTasksService.BUILT_IN_CLIENT_ID
        )
        assertEquals(
            GoogleTasksService.BUILT_IN_CALLBACK_SCHEME,
            GoogleTasksService.reverseDnsClientScheme(GoogleTasksService.BUILT_IN_CLIENT_ID)
        )
        assertEquals(GoogleTasksService.BUILT_IN_CLIENT_ID, GoogleTasksConfigEnvelope().effectiveClientId)
        assertFalse(GoogleTasksConfigEnvelope().isConnected)
        assertTrue(GoogleTasksConfigEnvelope(refreshToken = "rt-1").isConnected)
    }

    @Test
    fun `all 5 Android strings_xml files contain all 27 v38_gtasks localization keys`() {
        val resRoot = sequenceOf(File("src/main/res"), File("app/src/main/res")).first { it.isDirectory }
        val requiredKeys = listOf(
            "v38_gtasks_title",
            "v38_gtasks_desc",
            "v38_gtasks_status_connected",
            "v38_gtasks_status_disconnected",
            "v38_gtasks_client_id_label",
            "v38_gtasks_client_id_placeholder",
            "v38_gtasks_client_secret_label",
            "v38_gtasks_setup_hint",
            "v38_gtasks_connect_btn",
            "v38_gtasks_disconnect_btn",
            "v38_gtasks_list_label",
            "v38_gtasks_default_list",
            "v38_gtasks_auto_import_label",
            "v38_gtasks_auto_import_desc",
            "v38_gtasks_after_import_label",
            "v38_gtasks_after_complete",
            "v38_gtasks_after_delete",
            "v38_gtasks_after_keep",
            "v38_gtasks_inbox_banner_title",
            "v38_gtasks_import_all_btn",
            "v38_gtasks_import_one_btn",
            "v38_gtasks_skip_btn",
            "v38_gtasks_refresh_btn",
            "v38_gtasks_imported_toast",
            "v38_gtasks_connected_toast",
            "v38_gtasks_disconnected_toast",
            "v38_gtasks_err_missing_client_id"
        )
        for (folder in listOf("values", "values-de", "values-fr", "values-it", "values-es")) {
            val xml = File(resRoot, "$folder/strings.xml").readText()
            for (key in requiredKeys) {
                assertTrue("Missing $key in $folder/strings.xml", xml.contains("""name="$key""""))
            }
        }
        assertEquals("3.12.1", BuildConfig.VERSION_NAME)
        assertEquals(150, BuildConfig.VERSION_CODE)
        assertFalse(BuildConfig.VERSION_NAME.contains("-"))
    }
}
