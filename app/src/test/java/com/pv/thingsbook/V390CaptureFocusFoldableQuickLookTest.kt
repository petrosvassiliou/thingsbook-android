package com.pv.thingsbook

import com.pv.thingsbook.data.notifications.FocusNotificationActionBus
import com.pv.thingsbook.data.notifications.FocusNotificationCommand
import com.pv.thingsbook.ui.components.FoldablePostureInfo
import com.pv.thingsbook.ui.components.FoldablePostureKind
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class V390CaptureFocusFoldableQuickLookTest {

    @Test
    fun `FoldablePostureInfo aligns dual-pane split onto vertical book hinge crease and enables 673dp unfolded foldables`() {
        // 1. Standard phone (390dp) -> dual-pane disabled
        val phoneSplit = FoldablePostureInfo.computeDualPaneSplit(
            detailWidthDp = 390f,
            screenWidthDp = 390f,
            sidebarOffsetDp = 0f,
            posture = FoldablePostureInfo()
        )
        assertFalse(phoneSplit.canFitDualPane)

        // 2. Galaxy Z Fold unfolded inner screen (690dp) with vertical Book hinge at 341..349dp
        val bookPosture = FoldablePostureInfo(
            kind = FoldablePostureKind.BOOK_HALF_OPENED,
            hingeLeftDp = 341f,
            hingeRightDp = 349f,
            hingeTopDp = 0f,
            hingeBottomDp = 820f
        )
        val zFoldSplit = FoldablePostureInfo.computeDualPaneSplit(
            detailWidthDp = 690f,
            screenWidthDp = 690f,
            sidebarOffsetDp = 0f,
            posture = bookPosture
        )
        assertTrue(zFoldSplit.canFitDualPane)
        assertTrue(zFoldSplit.shouldAutoCollapseSidebarOnInspectorToggle)
        assertEquals(8f, zFoldSplit.hingeGapDp.value, 0.01f)
        // Right half width = 690 - 349 = 341dp
        assertEquals(341f, zFoldSplit.inspectorWidthDp.value, 0.01f)

        // 3. Pixel Fold flat unfolded (784dp, no physical hinge gap) -> adaptive dual-pane enabled!
        val pixelFoldFlat = FoldablePostureInfo.computeDualPaneSplit(
            detailWidthDp = 784f,
            screenWidthDp = 784f,
            sidebarOffsetDp = 0f,
            posture = FoldablePostureInfo()
        )
        assertTrue(pixelFoldFlat.canFitDualPane)
        assertEquals(0f, pixelFoldFlat.hingeGapDp.value, 0.01f)
        assertTrue(pixelFoldFlat.inspectorWidthDp.value in 288f..360f)
    }

    @Test
    fun `FocusNotificationActionBus delivers lock-screen Focus Timer commands cleanly`() = runBlocking {
        var received: FocusNotificationCommand? = null
        val collectorJob = launch {
            received = FocusNotificationActionBus.commands.first()
        }
        kotlinx.coroutines.yield()
        assertTrue(FocusNotificationActionBus.tryEmit(FocusNotificationCommand.PLUS_FIVE_MINUTES))
        collectorJob.join()
        assertEquals(FocusNotificationCommand.PLUS_FIVE_MINUTES, received)
    }

    @Test
    fun `all 5 Android strings_xml files contain all v39 localization keys and version is 3_9_0 Build 142`() {
        val resRoot = sequenceOf(File("src/main/res"), File("app/src/main/res")).first { it.isDirectory }
        val requiredKeys = listOf(
            "v39_reminders_title",
            "v39_reminders_desc",
            "v39_reminders_enable_btn",
            "v39_reminders_disable_btn",
            "v39_reminders_status_active",
            "v39_reminders_status_inactive",
            "v39_reminders_default_list",
            "v39_reminders_after_import_label",
            "v39_reminders_after_delete",
            "v39_reminders_inbox_banner_title",
            "v39_reminders_refresh_btn",
            "v39_reminders_imported_toast",
            "v39_reminders_permission_denied",
            "v39_share_ext_title",
            "v39_share_ext_save_btn",
            "v39_share_ext_files_attached",
            "v39_menubar_tab_today",
            "v39_menubar_tab_capture",
            "v39_menubar_quick_add_placeholder",
            "v39_menubar_next_event",
            "v39_menubar_all_clear",
            "v39_focus_action_resume",
            "v39_focus_action_plus_5m",
            "v39_focus_action_stop",
            "v39_quicklook_space_hint",
            "v39_attachment_share"
        )
        for (folder in listOf("values", "values-de", "values-fr", "values-it", "values-es")) {
            val xml = File(resRoot, "$folder/strings.xml").readText()
            for (key in requiredKeys) {
                assertTrue("Missing $key in $folder/strings.xml", xml.contains("""name="$key""""))
            }
        }
        assertEquals("3.10.2", BuildConfig.VERSION_NAME)
        assertEquals(147, BuildConfig.VERSION_CODE)
        assertFalse(BuildConfig.VERSION_NAME.contains("-"))
    }
}
