import SwiftUI
import AppKit
import Combine
import Carbon.HIToolbox
import ThingsbookCore

public struct QuickEntrySheetView: View {
    @ObservedObject var store: ThingsbookStore
    public var isMenuBarPopover: Bool = false
    public var isFloatingHUD: Bool = false
    public var onSaved: (() -> Void)? = nil
    public var onDismissed: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    @StateObject private var voiceController = MacVoiceDictationController()
    @State private var title: String = ""
    @State private var notes: String = ""
    @State private var selectedDestKey: String = "inbox"
    @State private var hasDeadline: Bool = false
    @State private var deadlineDate: Date = Date()
    @State private var isSmartParsing: Bool = false
    @State private var menuBarMode: String = "today"
    @State private var menuBarTab: String = "today"
    @State private var miniTodayQuickTitle: String = ""
    @FocusState private var titleFocused: Bool

    public init(
        store: ThingsbookStore,
        isMenuBarPopover: Bool = false,
        isFloatingHUD: Bool = false,
        onSaved: (() -> Void)? = nil,
        onDismissed: (() -> Void)? = nil
    ) {
        self.store = store
        self.isMenuBarPopover = isMenuBarPopover
        self.isFloatingHUD = isFloatingHUD
        self.onSaved = onSaved
        self.onDismissed = onDismissed
    }

    private var activeProjects: [Project] {
        store.projects.filter { $0.status == .active }.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var parsedSmartSyntax: ParsedSmartSyntax {
        store.parseSmartSyntax(title)
    }

    private var resolvedDestination: QuickShareDestination {
        if selectedDestKey == "today" {
            return .today
        } else if selectedDestKey == "evening" {
            return .thisEvening
        } else if selectedDestKey == "anytime" {
            return .anytime
        } else if selectedDestKey == "someday" {
            return .someday
        } else if selectedDestKey.hasPrefix("area:") {
            return .area(String(selectedDestKey.dropFirst(5)))
        } else if selectedDestKey.hasPrefix("proj:") {
            return .project(String(selectedDestKey.dropFirst(5)))
        }
        return .inbox
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let appIcon = ThingsResourceLoader.appIconImage() {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)
                } else {
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ThingsMacPalette.accentBlue)
                }
                Text(store.tr("topbar_tooltip_quick_entry"))
                    .font(.system(size: 14.5, weight: .bold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                if isMenuBarPopover {
                    HStack(spacing: 4) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(ThingsMacPalette.todayYellow)
                        Text("\(store.todayTotalBadgeCount) · \(store.tr("view_today"))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ThingsMacPalette.accentBlue)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(ThingsMacPalette.accentBlue.opacity(0.13))
                    )
                } else if isFloatingHUD {
                    Text("⌃⌥Space")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            if isMenuBarPopover, let focus = store.focusTimer {
                menuBarActiveFocusCard(focus)
            }

            if isMenuBarPopover {
                HStack {
                    Spacer(minLength: 0)
                    Picker("", selection: $menuBarMode) {
                        Text(store.tr("v39_menubar_tab_today")).tag("today")
                        Text(store.tr("v39_menubar_tab_capture")).tag("capture")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer(minLength: 0)
                }
            }

            if isMenuBarPopover && menuBarMode == "today" {
                menuBarMiniTodayCompanionBody
            } else {
                // Title input + 1-Tap Voice Dictation Button
                HStack(spacing: 8) {
                    TextField(store.tr("placeholder_todo_title"), text: $title)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13.5, weight: .medium))
                        .focused($titleFocused)
                        .onSubmit(saveQuickTask)

                    Button {
                        toggleDictation()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: voiceController.isRecording ? "waveform.circle.fill" : "mic.fill")
                                .font(.system(size: 13, weight: .semibold))
                            if !isMenuBarPopover {
                                Text(voiceController.isRecording ? store.tr("macos_voice_stop") : store.tr("voice_capture_btn"))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                        }
                        .foregroundStyle(voiceController.isRecording ? .white : ThingsMacPalette.accentBlue)
                        .padding(.horizontal, isMenuBarPopover ? 8 : 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(voiceController.isRecording ? ThingsMacPalette.deadlineCrimson : ThingsMacPalette.accentBlue.opacity(0.12))
                        )
                    }
                    .buttonStyle(.plain)
                    .thingsTooltip(voiceController.isRecording ? store.tr("macos_voice_stop") : store.tr("voice_capture_prompt"))
                }

                if parsedSmartSyntax.hasAnyMatch {
                    SmartSyntaxPreviewPillsView(
                        store: store,
                        parsed: parsedSmartSyntax,
                        showDetectedLabel: !isMenuBarPopover
                    )
                }

                if voiceController.isRecording {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(ThingsMacPalette.deadlineCrimson)
                            .frame(width: 7, height: 7)
                        Text(store.tr("macos_voice_listening"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ThingsMacPalette.deadlineCrimson)
                        Spacer()
                    }
                }

                ZStack(alignment: .topLeading) {
                    if notes.isEmpty {
                        Text(store.tr("placeholder_notes"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 6)
                            .padding(.leading, 6)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $notes)
                        .font(.system(size: 12.5))
                        .frame(height: 68)
                        .padding(3)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                }

                // 1-Tap Gemini Smart Parse Pill when spoken/typed brain dump is present
                if !combinedCaptureText.isEmpty {
                    HStack {
                        Button {
                            runSmartParse()
                        } label: {
                            HStack(spacing: 5) {
                                if isSmartParsing {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(store.tr("voice_smart_parse_gemini"))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(ThingsMacPalette.geminiPurple)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(ThingsMacPalette.geminiPurple.opacity(0.13))
                            )
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(isSmartParsing)
                        .thingsTooltip(store.tr("gemini_brain_dump_action"))

                        Spacer()
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        destinationPicker
                            .frame(maxWidth: hasDeadline ? 196 : 240)

                        Toggle(store.tr("action_deadline"), isOn: $hasDeadline)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: true, vertical: false)

                        if hasDeadline {
                            DatePicker("", selection: $deadlineDate, displayedComponents: [.date])
                                .environment(\.locale, store.preferences.language.locale)
                                .labelsHidden()
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        destinationPicker
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 10) {
                            Toggle(store.tr("action_deadline"), isOn: $hasDeadline)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 12))
                                .fixedSize(horizontal: true, vertical: false)

                            if hasDeadline {
                                DatePicker("", selection: $deadlineDate, displayedComponents: [.date])
                                    .environment(\.locale, store.preferences.language.locale)
                                    .labelsHidden()
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            Spacer(minLength: 0)
                        }
                    }
                }

                if !isMenuBarPopover {
                    Text(store.tr("macos_quick_entry_shortcut_hint"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                footerActionRow
            }
        }
        .padding(16)
        .frame(width: isMenuBarPopover ? 452 : 472)
        .background {
            if isFloatingHUD {
                ZStack {
                    MacVisualEffectBackground(material: .popover, blendingMode: .behindWindow, isEmphasized: true)
                    ThingsMacPalette.cardSurface.opacity(0.88)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .overlay {
            if isFloatingHUD {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.9)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isFloatingHUD ? 18 : 0, style: .continuous))
        .onExitCommand {
            if !isMenuBarPopover {
                dismissQuickEntry()
            }
        }
        .onAppear {
            if isMenuBarPopover {
                store.wakeSyncOnInteractiveSurfaceAppear()
            }
            syncPrefillAndContext()
            titleFocused = true
        }
        .onChange(of: store.isQuickEntryPresented) { _, presented in
            if presented && !isMenuBarPopover {
                syncPrefillAndContext()
                DispatchQueue.main.async {
                    titleFocused = true
                }
            }
        }
        .onDisappear {
            voiceController.stopRecording()
        }
    }

    private func syncPrefillAndContext() {
        if !isMenuBarPopover {
            title = store.quickEntryPrefillTitle
            notes = store.quickEntryPrefillNotes
            switch store.selectedDestination {
            case .project(let pid) where activeProjects.contains(where: { $0.id == pid }):
                selectedDestKey = "proj:\(pid)"
            case .area(let aid) where store.areas.contains(where: { $0.id == aid }):
                selectedDestKey = "area:\(aid)"
            case .smartView(.today):
                selectedDestKey = "today"
            case .smartView(.anytime):
                selectedDestKey = "anytime"
            case .smartView(.someday):
                selectedDestKey = "someday"
            default:
                selectedDestKey = "inbox"
            }
            if store.quickEntryAutoStartVoice {
                store.quickEntryAutoStartVoice = false
                if !voiceController.isRecording {
                    toggleDictation()
                }
            }
        } else if let savedProj = store.preferences.menuBarSelectedProjectId,
                  activeProjects.contains(where: { $0.id == savedProj }) {
            menuBarTab = "project"
            selectedDestKey = "proj:\(savedProj)"
        }
    }

    private func dismissQuickEntry() {
        voiceController.stopRecording()
        store.quickEntryPrefillTitle = ""
        store.quickEntryPrefillNotes = ""
        store.quickEntryAutoStartVoice = false
        if isFloatingHUD {
            store.isQuickEntryPresented = false
            onDismissed?()
        } else {
            onDismissed?()
            dismiss()
        }
    }

    private func menuBarActiveFocusCard(_ focus: FocusTimerState) -> some View {
        let tint = focus.isBreakMode ? ThingsMacPalette.anytimeTeal : ThingsMacPalette.accentBlue
        let total = max(1, focus.totalSeconds)
        let elapsedRatio = min(1.0, max(0.0, Double(total - focus.remainingSeconds) / Double(total)))
        let pauseLabel = focus.isPaused ? store.tr("focus_timer_resume") : store.tr("focus_timer_pause")

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: focus.isBreakMode ? "cup.and.saucer.fill" : "timer")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)

                VStack(alignment: .leading, spacing: 1) {
                    Text(store.tr(focus.isBreakMode ? "v32_zen_break_active" : "focus_timer_active_label").uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                    Text(focus.taskTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Text(focus.formattedCountdown)
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: true, vertical: false)
            }

            ProgressView(value: elapsedRatio)
                .progressViewStyle(.linear)
                .tint(tint)

            HStack(spacing: 6) {
                Button {
                    store.toggleFocusTimerPause()
                } label: {
                    Label(pauseLabel, systemImage: focus.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)

                Button(store.tr("focus_timer_plus_5m")) {
                    store.addFiveMinutesToFocusTimer()
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)

                if !focus.isBreakMode {
                    Button {
                        if let task = store.allOpenTasks.first(where: { $0.id == focus.taskId }) {
                            store.toggleTaskCompletion(task)
                        }
                        store.stopFocusTimer()
                    } label: {
                        Label(store.tr("action_complete"), systemImage: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ThingsMacPalette.logbookGreen)
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 0)

                Button {
                    store.stopFocusTimer()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .thingsTooltip(store.tr("action_cancel"))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(tint.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(tint.opacity(0.24), lineWidth: 0.85)
                )
        )
    }

    private var destinationPicker: some View {
        Picker(store.tr("quick_share_destination_label"), selection: $selectedDestKey) {
            Text(store.tr("view_inbox")).tag("inbox")
            Text(store.tr("view_today")).tag("today")
            Text(store.tr("view_this_evening")).tag("evening")
            Text(store.tr("view_anytime")).tag("anytime")
            Text(store.tr("view_someday")).tag("someday")
            if !store.areas.isEmpty {
                Divider()
                ForEach(store.areas) { area in
                    Text("▣ \(area.title)").tag("area:\(area.id)")
                }
            }
            if !activeProjects.isEmpty {
                Divider()
                ForEach(activeProjects) { proj in
                    Text("📁 \(proj.title)").tag("proj:\(proj.id)")
                }
            }
        }
        .labelsHidden()
    }

    @ViewBuilder
    private var footerActionRow: some View {
        if !isMenuBarPopover {
            HStack(spacing: 8) {
                Button(store.tr("action_cancel")) {
                    dismissQuickEntry()
                }
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                saveTaskButton
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    menuBarOpenAppButton
                    menuBarQuitButton
                    Spacer(minLength: 8)
                    saveTaskButton
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        menuBarOpenAppButton
                        menuBarQuitButton
                        Spacer(minLength: 0)
                    }
                    HStack {
                        Spacer(minLength: 0)
                        saveTaskButton
                    }
                }
            }
        }
    }

    private var menuBarOpenAppButton: some View {
        Button(store.tr("macos_menubar_open_app")) {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var menuBarQuitButton: some View {
        Button(store.tr("macos_menubar_quit")) {
            NSApplication.shared.terminate(nil)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var saveTaskButton: some View {
        Button(store.tr("action_save")) {
            saveQuickTask()
        }
        .buttonStyle(.borderedProminent)
        .tint(ThingsMacPalette.accentBlue)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSmartParsing)
    }

    @ViewBuilder
    private var menuBarMiniTodayCompanionBody: some View {
        if let nextEvent = nextUpcomingTodayEvent() {
            let tf: DateFormatter = {
                let f = DateFormatter()
                f.locale = store.preferences.language.locale
                f.dateFormat = "HH:mm"
                return f
            }()
            let timeStr = nextEvent.isAllDay
                ? store.tr("calendar_all_day")
                : tf.string(from: Date(timeIntervalSince1970: Double(nextEvent.startMillis) / 1000.0))

            HStack(spacing: 7) {
                Image(systemName: "calendar")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ThingsMacPalette.accentBlue)
                Text("\(store.tr("v39_menubar_next_event")): \(timeStr)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ThingsMacPalette.accentBlue)
                Text(nextEvent.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(ThingsMacPalette.accentBlue.opacity(0.08))
            )
        }

        menuBarQuickListSection

        HStack(spacing: 7) {
            TextField(store.tr("v39_menubar_quick_add_placeholder"), text: $miniTodayQuickTitle)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onSubmit {
                    submitMiniTodayQuickAdd()
                }

            Button {
                submitMiniTodayQuickAdd()
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        miniTodayQuickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? Color.secondary.opacity(0.45)
                            : ThingsMacPalette.accentBlue
                    )
            }
            .buttonStyle(.plain)
            .disabled(miniTodayQuickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        Divider()

        HStack(spacing: 8) {
            menuBarOpenAppButton
            Spacer(minLength: 8)
            menuBarQuitButton
        }
    }

    private func nextUpcomingTodayEvent() -> CalendarEventItem? {
        guard store.preferences.calendarEventsEnabled else { return nil }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let todayStart = DateEpochConverter.startOfDayMillis(for: Date())
        let tomorrowStart = todayStart + 86_400_000
        return store.calendarEvents
            .filter { $0.endMillis > nowMs && $0.startMillis < tomorrowStart }
            .sorted { $0.startMillis < $1.startMillis }
            .first
    }

    private func submitMiniTodayQuickAdd() {
        let trimmed = miniTodayQuickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if menuBarTab == "project",
           let projId = store.preferences.menuBarSelectedProjectId,
           activeProjects.contains(where: { $0.id == projId }) {
            _ = try? store.database.createTask(
                title: trimmed,
                scheduleState: .anytime,
                projectId: projId
            )
        } else {
            _ = try? store.database.createTask(
                title: trimmed,
                scheduleState: .today,
                whenDate: DateEpochConverter.startOfDayMillis(for: Date())
            )
        }
        miniTodayQuickTitle = ""
        store.reloadSnapshot()
        store.scheduleCloudSyncDebounced()
    }

    @ViewBuilder
    private var menuBarQuickListSection: some View {
        Divider()
        HStack(spacing: 6) {
            menuBarBentoTabButton(
                id: "today",
                icon: "sun.max.fill",
                iconColor: ThingsMacPalette.todayYellow,
                label: store.tr("view_today")
            ) {
                menuBarTab = "today"
                store.preferences.menuBarSelectedProjectId = nil
            }
            menuBarBentoTabButton(
                id: "project",
                icon: "folder.fill",
                iconColor: ThingsMacPalette.accentBlue,
                label: store.tr("widget_pin_project_tab")
            ) {
                menuBarTab = "project"
                if store.preferences.menuBarSelectedProjectId == nil, let first = activeProjects.first {
                    store.preferences.menuBarSelectedProjectId = first.id
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )

        if menuBarTab == "project" {
            if activeProjects.isEmpty {
                Text(store.tr("empty_view"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                let currentProjId = Binding<String>(
                    get: {
                        if let saved = store.preferences.menuBarSelectedProjectId,
                           activeProjects.contains(where: { $0.id == saved }) {
                            return saved
                        }
                        return activeProjects.first?.id ?? ""
                    },
                    set: { newId in
                        store.preferences.menuBarSelectedProjectId = newId
                        selectedDestKey = "proj:\(newId)"
                    }
                )

                Picker(store.tr("entity_project"), selection: currentProjId) {
                    ForEach(activeProjects) { proj in
                        Text("📁 \(proj.title)").tag(proj.id)
                    }
                }
                .labelsHidden()

                let projTasks = store.tasksForProject(currentProjId.wrappedValue)
                if projTasks.isEmpty {
                    Text(store.tr("empty_view"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(projTasks.prefix(10)) { task in
                                menuBarTaskRow(task)
                            }
                        }
                    }
                    .frame(maxHeight: 230)
                }
            }
        } else {
            let todayCombined = store.todayDaytimeTasks + store.thisEveningTasks
            if todayCombined.isEmpty {
                Text(store.tr("v39_menubar_all_clear"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(todayCombined.prefix(10)) { task in
                            menuBarTaskRow(task)
                        }
                    }
                }
                .frame(maxHeight: 230)
            }
        }
    }

    private func menuBarBentoTabButton(
        id: String,
        icon: String,
        iconColor: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        let isActive = menuBarTab == id
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isActive ? iconColor : .secondary)
                Text(label)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(isActive ? ThingsMacPalette.accentBlue.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(isActive ? ThingsMacPalette.accentBlue.opacity(0.30) : Color.clear, lineWidth: 0.9)
            )
        }
        .buttonStyle(.plain)
    }

    private func menuBarTaskRow(_ task: TaskItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ThingsCheckboxButton(
                status: task.status,
                isMilestone: task.isMilestone,
                isInProgress: task.isInProgress,
                helpText: store.tr("macos_checkbox_help"),
                onToggleComplete: { store.toggleTaskCompletion(task) },
                onCancelTask: { store.cancelTask(task) },
                onToggleInProgress: { store.toggleTaskInProgress(task) }
            )
            .padding(.top, 1)
            Text(task.title.isEmpty ? store.tr("macos_untitled_todo") : task.title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                if task.status == .open && task.isInProgress {
                    Image(systemName: "circle.lefthalf.filled")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(ThingsMacPalette.somedayAmber)
                }
                if let firstTag = task.tags.first {
                    Text(firstTag.title)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(ThingsMacPalette.accentBlue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(ThingsMacPalette.accentBlue.opacity(0.12)))
                }
                if !task.attachments.isEmpty {
                    Image(systemName: "paperclip")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                if task.status == .open && store.focusTimer?.taskId != task.id {
                    Button {
                        store.startFocusTimer(for: task)
                    } label: {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ThingsMacPalette.accentBlue.opacity(0.85))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .thingsTooltip(store.tr("focus_timer_active_label"))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private var combinedCaptureText: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return n }
        if n.isEmpty { return t }
        return "\(t)\n\(n)"
    }

    private func toggleDictation() {
        voiceController.toggleRecording(
            locale: store.preferences.language.locale,
            onTranscript: { spoken in
                let lines = spoken.components(separatedBy: .newlines)
                title = String((lines.first ?? spoken).prefix(240))
                if lines.count > 1 {
                    notes = lines.dropFirst().joined(separator: "\n")
                }
            },
            onUnavailable: {
                store.showToast(store.tr("voice_not_available"))
            }
        )
    }

    private func runSmartParse() {
        voiceController.stopRecording()
        let dump = combinedCaptureText
        guard !dump.isEmpty else { return }
        isSmartParsing = true
        let dest = resolvedDestination
        Task {
            let count = await store.smartParseVoiceDump(rawText: dump, defaultDestination: dest)
            await MainActor.run {
                isSmartParsing = false
                if count > 0 {
                    title = ""
                    notes = ""
                    hasDeadline = false
                    deadlineDate = Date()
                    store.quickEntryPrefillTitle = ""
                    store.quickEntryPrefillNotes = ""
                    onSaved?()
                    if !isMenuBarPopover {
                        dismissQuickEntry()
                    }
                }
            }
        }
    }

    private func saveQuickTask() {
        voiceController.stopRecording()
        let parsed = parsedSmartSyntax
        let cleanTitle = parsed.cleanTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }

        var effectiveDest = resolvedDestination
        if let proj = parsed.matchedProject {
            effectiveDest = .project(proj.id)
        } else if let area = parsed.matchedArea {
            effectiveDest = .area(area.id)
        }

        let explicitDl = hasDeadline ? DateEpochConverter.startOfDayMillis(for: deadlineDate) : nil
        let finalDl = parsed.deadline ?? explicitDl

        store.quickCaptureTask(
            title: cleanTitle,
            notes: notes,
            destination: effectiveDest,
            scheduleStateOverride: parsed.scheduleState,
            whenDate: parsed.whenDate,
            deadline: finalDl,
            durationMinutes: parsed.durationMinutes,
            tagIds: parsed.matchedTagIds,
            isMilestone: parsed.isMilestone,
            isInProgress: parsed.isInProgress
        )
        title = ""
        notes = ""
        hasDeadline = false
        deadlineDate = Date()
        store.quickEntryPrefillTitle = ""
        store.quickEntryPrefillNotes = ""
        onSaved?()
        if !isMenuBarPopover {
            dismissQuickEntry()
        }
    }
}

// MARK: - Group 3: Spotlight-Style Floating Global Quick Entry HUD (NSPanel + Carbon RegisterEventHotKey)

public final class ThingsQuickEntryFloatingPanel: NSPanel {
    public var onCancelRequested: (() -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { false }

    override public func cancelOperation(_ sender: Any?) {
        onCancelRequested?()
    }
}

@MainActor
public final class MacQuickEntryHUDController {
    public static let shared = MacQuickEntryHUDController()

    private static let hotKeySignature: OSType = 0x5442_5145 // 'TBQE'
    private static let quickEntryHotKeyID: UInt32 = 1
    private static let voiceQuickEntryHotKeyID: UInt32 = 2

    private weak var store: ThingsbookStore?
    private var panel: ThingsQuickEntryFloatingPanel?
    private var presentationCancellable: AnyCancellable?
    private var lockCancellable: AnyCancellable?
    private var resignKeyObserver: NSObjectProtocol?
    private var hotKeyEventHandlerRef: EventHandlerRef?
    private var quickEntryHotKeyRef: EventHotKeyRef?
    private var voiceQuickEntryHotKeyRef: EventHotKeyRef?

    private init() {}

    public func bind(to primaryStore: ThingsbookStore) {
        guard store !== primaryStore else { return }
        store = primaryStore
        installGlobalHotKeysIfNeeded()

        presentationCancellable = primaryStore.$isQuickEntryPresented
            .removeDuplicates()
            .sink { [weak self] presented in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if presented {
                        self.showHUD()
                    } else {
                        self.hideHUD()
                    }
                }
            }

        lockCancellable = primaryStore.$isLocked
            .removeDuplicates()
            .sink { [weak self] locked in
                if locked {
                    Task { @MainActor [weak self] in
                        self?.store?.isQuickEntryPresented = false
                        self?.hideHUD()
                    }
                }
            }
    }

    public func showHUD() {
        guard let store, !store.isLocked else { return }
        let hudPanel = ensurePanel(for: store)

        if let hostView = hudPanel.contentView {
            hostView.layoutSubtreeIfNeeded()
            let fitting = hostView.fittingSize
            if fitting.width > 200 && fitting.height > 120 {
                hudPanel.setContentSize(fitting)
            }
        }

        let mouseLoc = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let screen = activeScreen {
            let visible = screen.visibleFrame
            let size = hudPanel.frame.size
            let originX = round(visible.midX - size.width / 2.0)
            let originY = round(visible.minY + visible.height * 0.60 - size.height / 2.0)
            let clampedY = min(max(visible.minY + 28, originY), visible.maxY - size.height - 24)
            hudPanel.setFrameOrigin(NSPoint(x: originX, y: clampedY))
        }

        hudPanel.alphaValue = 1.0
        hudPanel.orderFrontRegardless()
        hudPanel.makeKey()
    }

    public func hideHUD() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func ensurePanel(for store: ThingsbookStore) -> ThingsQuickEntryFloatingPanel {
        if let existing = panel {
            return existing
        }

        let initialRect = NSRect(x: 0, y: 0, width: 472, height: 300)
        let created = ThingsQuickEntryFloatingPanel(contentRect: initialRect)
        created.onCancelRequested = { [weak self] in
            Task { @MainActor [weak self] in
                self?.store?.isQuickEntryPresented = false
                self?.hideHUD()
            }
        }

        let rootView = QuickEntrySheetView(
            store: store,
            isMenuBarPopover: false,
            isFloatingHUD: true,
            onSaved: { [weak self] in
                self?.store?.isQuickEntryPresented = false
                self?.hideHUD()
            },
            onDismissed: { [weak self] in
                self?.store?.isQuickEntryPresented = false
                self?.hideHUD()
            }
        )
        .preferredColorScheme(store.resolvedColorScheme)

        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        created.contentView = hosting

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: created,
            queue: .main
        ) { [weak self, weak created] _ in
            MainActor.assumeIsolated {
                guard let self, let created, created.isVisible else { return }
                // Keep HUD open while interacting with attached DatePicker / Picker popovers or menus
                if let childWins = created.childWindows, !childWins.isEmpty {
                    return
                }
                if let keyWin = NSApp.keyWindow {
                    let cls = NSStringFromClass(type(of: keyWin))
                    if cls.contains("Popover") || cls.contains("Menu") || keyWin.parent === created {
                        return
                    }
                }
                self.store?.isQuickEntryPresented = false
                self.hideHUD()
            }
        }

        panel = created
        return created
    }

    private func installGlobalHotKeysIfNeeded() {
        guard hotKeyEventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ in
            guard let eventRef else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == MacQuickEntryHUDController.hotKeySignature else {
                return noErr
            }
            let pressedID = hotKeyID.id
            Task { @MainActor in
                MacQuickEntryHUDController.shared.handleGlobalHotKeyPressed(id: pressedID)
            }
            return noErr
        }

        var handlerRef: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &handlerRef
        )
        if installStatus == noErr {
            hotKeyEventHandlerRef = handlerRef
        }

        // ⌃⌥Space -> Toggle Floating Global Quick Entry HUD
        let qeHotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.quickEntryHotKeyID)
        var qeRef: EventHotKeyRef?
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(controlKey | optionKey),
            qeHotKeyID,
            GetApplicationEventTarget(),
            0,
            &qeRef
        )
        quickEntryHotKeyRef = qeRef

        // ⌃⌥⇧Space -> Open Floating Global Quick Entry HUD with Voice Dictation
        let voiceHotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.voiceQuickEntryHotKeyID)
        var voiceRef: EventHotKeyRef?
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(controlKey | optionKey | shiftKey),
            voiceHotKeyID,
            GetApplicationEventTarget(),
            0,
            &voiceRef
        )
        voiceQuickEntryHotKeyRef = voiceRef
    }

    private func handleGlobalHotKeyPressed(id: UInt32) {
        guard let store, !store.isLocked else { return }
        if id == Self.voiceQuickEntryHotKeyID {
            store.presentQuickEntryHUD(autoStartVoice: true, toggleIfOpen: false)
        } else {
            store.presentQuickEntryHUD(autoStartVoice: false, toggleIfOpen: true)
        }
    }
}
