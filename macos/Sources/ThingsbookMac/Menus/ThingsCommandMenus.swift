import SwiftUI
import AppKit
import ThingsbookCore

public struct ThingsCommandMenus: Commands {
    @ObservedObject var store: ThingsbookStore
    @FocusedObject private var focusedStore: ThingsbookStore?
    @Environment(\.openSettings) private var openSettings

    public init(store: ThingsbookStore) {
        self.store = store
    }

    @MainActor
    private var activeStore: ThingsbookStore {
        focusedStore ?? store
    }

    @MainActor
    private static func isTextInputActive() -> Bool {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            return true
        }
        return false
    }

    @MainActor
    private var isCommandBlocked: Bool {
        activeStore.isLocked || activeStore.isTimelineFullScreen || activeStore.activeSheet != nil
    }

    @MainActor
    private func isShortcutBlocked() -> Bool {
        isCommandBlocked || Self.isTextInputActive()
    }

    @MainActor
    private var pinTargetIds: [String] {
        if !activeStore.selectedTaskIds.isEmpty {
            return Array(activeStore.selectedTaskIds)
        }
        if let exp = activeStore.expandedTaskId {
            return [exp]
        }
        return []
    }

    @MainActor
    private var allPinTargetsPinned: Bool {
        let ids = pinTargetIds
        guard !ids.isEmpty else { return false }
        let matches = (activeStore.allOpenTasks + activeStore.logbookTasks).filter { ids.contains($0.id) }
        return !matches.isEmpty && matches.allSatisfy(\.isPinned)
    }

    @MainActor
    private var allTargetsMilestone: Bool {
        let ids = pinTargetIds
        guard !ids.isEmpty else { return false }
        let matches = (activeStore.allOpenTasks + activeStore.logbookTasks).filter { ids.contains($0.id) }
        return !matches.isEmpty && matches.allSatisfy(\.isMilestone)
    }

    @MainActor
    private var openInProgressTargetTasks: [TaskItem] {
        let ids = pinTargetIds
        guard !ids.isEmpty else { return [] }
        return activeStore.allOpenTasks.filter { ids.contains($0.id) && $0.status == .open && !$0.isDeleted }
    }

    @MainActor
    private var allTargetsInProgress: Bool {
        let matches = openInProgressTargetTasks
        return !matches.isEmpty && matches.allSatisfy(\.isInProgress)
    }

    public var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(activeStore.tr("settings_updates_search_btn") + "…") {
                guard !isCommandBlocked else { return }
                let root = activeStore.primaryStore ?? activeStore
                root.settingsTab = .about
                root.isSettingsPresented = false
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
                Task {
                    _ = await root.performManualUpdateCheck()
                }
            }
            .disabled(isCommandBlocked)
        }

        CommandGroup(replacing: .newItem) {
            Button(activeStore.tr("entity_new_todo")) {
                guard !isCommandBlocked else { return }
                activeStore.createNewTaskInCurrentContext()
            }
            .keyboardShortcut("n", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("macos_menubar_quick_entry")) {
                guard !activeStore.isLocked else { return }
                activeStore.presentQuickEntryHUD(prefillTitle: "", prefillNotes: "", autoStartVoice: false, toggleIfOpen: true)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(activeStore.isLocked)

            Button(activeStore.tr("shortcut_voice_capture_short")) {
                guard !activeStore.isLocked else { return }
                activeStore.presentQuickEntryHUD(prefillTitle: "", prefillNotes: "", autoStartVoice: true, toggleIfOpen: false)
            }
            .keyboardShortcut("v", modifiers: [.command, .shift, .control])
            .disabled(activeStore.isLocked)

            Button(activeStore.tr("macos_new_window")) {
                guard !activeStore.isLocked else { return }
                activeStore.openInNewWindow()
            }
            .keyboardShortcut("n", modifiers: [.command, .option, .control])
            .disabled(activeStore.isLocked)

            Button(activeStore.tr(MacDesktopWidgetController.shared.isVisible ? "macos_desktop_widget_hide" : "macos_desktop_widget_show")) {
                guard !activeStore.isLocked else { return }
                let root = activeStore.primaryStore ?? activeStore
                MacDesktopWidgetController.shared.bind(to: root)
                MacDesktopWidgetController.shared.toggleWidget()
            }
            .keyboardShortcut("w", modifiers: [.command, .option, .control])
            .disabled(activeStore.isLocked)

            Divider()

            Button(activeStore.tr("entity_new_project")) {
                guard !isCommandBlocked else { return }
                activeStore.newProjectDefaultAreaId = nil
                activeStore.isNewProjectSheetPresented = true
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("v2_templates_title")) {
                guard !isCommandBlocked else { return }
                activeStore.templatesInitialTab = .gallery
                activeStore.isTemplatesSheetPresented = true
            }
            .disabled(isCommandBlocked)

            Button(activeStore.tr("v2_import_markdown_title")) {
                guard !isCommandBlocked else { return }
                activeStore.templatesInitialTab = .importOutline
                activeStore.isTemplatesSheetPresented = true
            }
            .disabled(isCommandBlocked)

            Button(activeStore.tr("v30_external_import_export_tab")) {
                guard !isCommandBlocked else { return }
                activeStore.templatesInitialTab = .externalImportExport
                activeStore.isTemplatesSheetPresented = true
            }
            .disabled(isCommandBlocked)

            if case .project(let selectedProjectId) = activeStore.selectedDestination {
                Menu(activeStore.tr("v30_external_export_section")) {
                    Button(activeStore.tr("v30_export_asana_csv")) {
                        guard !isCommandBlocked else { return }
                        activeStore.exportProjectExternalInteractively(projectId: selectedProjectId, format: .asanaCsv)
                    }
                    Button(activeStore.tr("v30_export_asana_json")) {
                        guard !isCommandBlocked else { return }
                        activeStore.exportProjectExternalInteractively(projectId: selectedProjectId, format: .asanaJson)
                    }
                    Divider()
                    Button(activeStore.tr("v30_export_planner_xlsx")) {
                        guard !isCommandBlocked else { return }
                        activeStore.exportProjectExternalInteractively(projectId: selectedProjectId, format: .plannerXlsx)
                    }
                    Button(activeStore.tr("v30_export_planner_csv")) {
                        guard !isCommandBlocked else { return }
                        activeStore.exportProjectExternalInteractively(projectId: selectedProjectId, format: .plannerCsv)
                    }
                }
                .disabled(isCommandBlocked)
            }

            Button(activeStore.tr("v2_save_as_template")) {
                guard !isCommandBlocked, case .project(let pid) = activeStore.selectedDestination else { return }
                activeStore.saveProjectAsTemplate(pid)
            }
            .disabled(isCommandBlocked || {
                if case .project = activeStore.selectedDestination { return false }
                return true
            }())

            Button(activeStore.tr("entity_new_area")) {
                guard !isCommandBlocked else { return }
                activeStore.isNewAreaSheetPresented = true
            }
            .keyboardShortcut("n", modifiers: [.command, .control])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("v30_perspective_new")) {
                guard !isCommandBlocked else { return }
                activeStore.editingPerspective = nil
                activeStore.isPerspectiveEditorPresented = true
            }
            .disabled(isCommandBlocked)

            Divider()

            Button(activeStore.tr("backup_create_button")) {
                guard !isCommandBlocked else { return }
                activeStore.exportBackupInteractively(password: nil)
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("backup_restore_button")) {
                guard !isCommandBlocked else { return }
                activeStore.importBackupInteractively()
            }
            .keyboardShortcut("i", modifiers: [.command, .option, .shift])
            .disabled(isCommandBlocked)
        }

        CommandGroup(replacing: .printItem) {
            Button(activeStore.tr("macos_action_print")) {
                guard !isCommandBlocked else { return }
                activeStore.printCurrentView()
            }
            .keyboardShortcut("p", modifiers: [.command])
            .disabled(isCommandBlocked)
        }

        CommandGroup(replacing: .undoRedo) {
            Button(activeStore.tr("action_undo")) {
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                    if let undoManager = responder.undoManager, undoManager.canUndo {
                        undoManager.undo()
                        return
                    }
                }
                guard !isCommandBlocked else { return }
                activeStore.performUndo()
            }
            .keyboardShortcut("z", modifiers: [.command])
            .disabled(isCommandBlocked || activeStore.undoBanner == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button(activeStore.tr("multiselect_select_all")) {
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                    responder.selectAll(nil)
                    return
                }
                guard !isCommandBlocked else { return }
                activeStore.selectAllVisibleTasks()
            }
            .keyboardShortcut("a", modifiers: [.command])
            .disabled(isCommandBlocked)
        }

        CommandMenu(activeStore.tr("macos_todo_menu")) {
            Button(activeStore.tr("action_complete")) {
                guard !isCommandBlocked else { return }
                activeStore.toggleSelectedTasksCompletion()
            }
            .keyboardShortcut(".", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr(allPinTargetsPinned ? "v25_unpin_task" : "v25_pin_task")) {
                guard !isShortcutBlocked() else { return }
                activeStore.togglePinForSelectedOrExpandedTasks()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(isCommandBlocked || pinTargetIds.isEmpty)

            Button(activeStore.tr(allTargetsMilestone ? "v30_remove_milestone" : "v30_mark_as_milestone")) {
                guard !isShortcutBlocked() else { return }
                activeStore.toggleMilestoneForSelectedOrExpandedTasks()
            }
            .disabled(isCommandBlocked || pinTargetIds.isEmpty)

            Button(activeStore.tr(allTargetsInProgress ? "v33_clear_in_progress" : "v33_mark_in_progress")) {
                guard !isShortcutBlocked() else { return }
                activeStore.toggleInProgressForSelectedOrExpandedTasks()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(isCommandBlocked || openInProgressTargetTasks.isEmpty)

            Button(activeStore.tr("action_duplicate_todo")) {
                guard !isShortcutBlocked() else { return }
                activeStore.duplicateSelectedOrExpandedTask()
            }
            .keyboardShortcut("d", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("action_copy_todo")) {
                guard !isShortcutBlocked() else { return }
                if activeStore.selectedTaskIds.count > 1 {
                    activeStore.copySelectedTasksToPasteboard()
                } else if let id = activeStore.expandedTaskId ?? activeStore.selectedTaskIds.first,
                          let task = (activeStore.allOpenTasks + activeStore.logbookTasks).first(where: { $0.id == id }) {
                    activeStore.copyTaskToPasteboard(task)
                }
            }
            .disabled(isCommandBlocked || (activeStore.expandedTaskId == nil && activeStore.selectedTaskIds.isEmpty))

            Button(activeStore.tr("action_attach_file")) {
                guard !isCommandBlocked else { return }
                activeStore.flushModalDraftsIfNeeded()
                if let id = activeStore.expandedTaskId ?? activeStore.selectedTaskIds.first {
                    activeStore.pickAndAttachFiles(taskId: id)
                } else if case .project(let pid) = activeStore.selectedDestination {
                    activeStore.pickAndAttachFiles(projectId: pid)
                }
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("action_focus_timer")) {
                guard !isCommandBlocked else { return }
                activeStore.flushModalDraftsIfNeeded()
                if let id = activeStore.expandedTaskId ?? activeStore.selectedTaskIds.first,
                   let task = activeStore.allOpenTasks.first(where: { $0.id == id }) {
                    activeStore.startFocusTimer(for: task)
                }
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(isCommandBlocked)

            Divider()

            Button(activeStore.tr("view_today")) {
                guard !isShortcutBlocked() else { return }
                scheduleSelected(.today)
            }
            .keyboardShortcut("t", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_this_evening")) {
                guard !isShortcutBlocked() else { return }
                scheduleSelected(.thisEvening)
            }
            .keyboardShortcut("e", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_someday")) {
                guard !isShortcutBlocked() else { return }
                scheduleSelected(.someday)
            }
            .keyboardShortcut("o", modifiers: [.command])
            .disabled(isCommandBlocked)

            let shortcutTags = activeStore.tags.filter { ($0.shortcut?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }
            if !shortcutTags.isEmpty {
                Divider()
                ForEach(shortcutTags) { tag in
                    if let firstChar = tag.shortcut?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().first {
                        Button("#\(tag.title)") {
                            guard !isShortcutBlocked() else { return }
                            activeStore.applyTagShortcut(String(firstChar))
                        }
                        .keyboardShortcut(KeyEquivalent(firstChar), modifiers: [.control])
                        .disabled(isCommandBlocked)
                    }
                }
            }

            Divider()

            Button(activeStore.tr("action_delete")) {
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                    responder.doCommand(by: #selector(NSStandardKeyBindingResponding.deleteToBeginningOfLine(_:)))
                    return
                }
                guard !isCommandBlocked else { return }
                activeStore.deleteSelectedTasks()
            }
            .keyboardShortcut(.delete, modifiers: [.command])
            .disabled(isCommandBlocked)
        }

        CommandMenu(activeStore.tr("macos_go_menu")) {
            Button(activeStore.tr("quick_find_title")) {
                guard !isCommandBlocked else { return }
                activeStore.isQuickFindPresented = true
            }
            .keyboardShortcut("k", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("v2_weekly_review_title")) {
                guard !isCommandBlocked else { return }
                activeStore.isWeeklyReviewPresented = true
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(isCommandBlocked)

            Divider()

            Button(activeStore.tr("view_inbox")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.inbox)
            }
            .keyboardShortcut("1", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_today")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.today)
            }
            .keyboardShortcut("2", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_upcoming")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.upcoming)
            }
            .keyboardShortcut("3", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_anytime")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.anytime)
            }
            .keyboardShortcut("4", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_someday")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.someday)
            }
            .keyboardShortcut("5", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_logbook")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.logbook)
            }
            .keyboardShortcut("6", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("view_trash")) {
                guard !isCommandBlocked else { return }
                activeStore.selectedDestination = .smartView(.trash)
            }
            .keyboardShortcut("7", modifiers: [.command])
            .disabled(isCommandBlocked)

            Divider()

            Button(activeStore.tr("areas_manage_title")) {
                guard !isCommandBlocked else { return }
                activeStore.isAreaManagerPresented = true
            }
            .disabled(isCommandBlocked)

            Button(activeStore.tr("tags_manage_title")) {
                guard !isCommandBlocked else { return }
                activeStore.isTagManagerPresented = true
            }
            .disabled(isCommandBlocked)

            Divider()

            Button(activeStore.tr("gemini_hub_title")) {
                guard !isCommandBlocked else { return }
                activeStore.geminiInitialTab = .brainDump
                activeStore.isGeminiSheetPresented = true
            }
            .keyboardShortcut("g", modifiers: [.command])
            .disabled(isCommandBlocked)

            Button(activeStore.tr("sync_action_now")) {
                guard !isCommandBlocked else { return }
                (activeStore.primaryStore ?? activeStore).syncNow()
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(isCommandBlocked)

            if case .project(let activeProjectId) = activeStore.selectedDestination {
                Divider()

                Button(activeStore.tr("v30_project_mode_list")) {
                    guard !isCommandBlocked else { return }
                    activeStore.setProjectViewMode(activeProjectId, mode: .list)
                }
                .keyboardShortcut("1", modifiers: [.command, .control])
                .disabled(isCommandBlocked)

                Button(activeStore.tr("v30_project_mode_board")) {
                    guard !isCommandBlocked else { return }
                    activeStore.setProjectViewMode(activeProjectId, mode: .board)
                }
                .keyboardShortcut("2", modifiers: [.command, .control])
                .disabled(isCommandBlocked)

                Button(activeStore.tr("v30_project_mode_roadmap")) {
                    guard !isCommandBlocked else { return }
                    activeStore.setProjectViewMode(activeProjectId, mode: .roadmap)
                }
                .keyboardShortcut("3", modifiers: [.command, .control])
                .disabled(isCommandBlocked)
            } else if case .area(let activeAreaId) = activeStore.selectedDestination {
                Divider()

                Button(activeStore.tr("v30_project_mode_list")) {
                    guard !isCommandBlocked else { return }
                    activeStore.setAreaViewMode(activeAreaId, mode: .list)
                }
                .keyboardShortcut("1", modifiers: [.command, .control])
                .disabled(isCommandBlocked)

                Button(activeStore.tr("v31_area_portfolio_timeline")) {
                    guard !isCommandBlocked else { return }
                    activeStore.setAreaViewMode(activeAreaId, mode: .roadmap)
                }
                .keyboardShortcut("2", modifiers: [.command, .control])
                .disabled(isCommandBlocked)
            }
        }
    }

    private func scheduleSelected(_ preset: ScheduleState) {
        activeStore.flushModalDraftsIfNeeded()
        let ids = !activeStore.selectedTaskIds.isEmpty ? Array(activeStore.selectedTaskIds) : (activeStore.expandedTaskId.map { [$0] } ?? [])
        activeStore.scheduleTasks(ids, to: preset)
    }
}
