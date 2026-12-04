import SwiftUI
import ThingsbookCore

struct IOSSmartListDetailView: View {
    @ObservedObject var store: ThingsbookStore
    let smartView: SmartView
    var selectedInspectorTaskId: String? = nil
    let onSelectTask: (TaskItem) -> Void
    let onNavigateToProject: (String) -> Void

    @State private var isAIPlanningDay = false

    var body: some View {
        List {
            tagFilterStripIfNeeded

            switch smartView {
            case .inbox:
                inboxSections
            case .today:
                todaySections
            case .upcoming:
                upcomingSections
            case .anytime:
                flatOpenTasksSection(
                    tasks: store.filterTasksByActiveTag(store.anytimeTasks),
                    emptyKey: "empty_view",
                    showWhenBadge: false
                )
            case .someday:
                flatOpenTasksSection(
                    tasks: store.filterTasksByActiveTag(store.somedayTasks),
                    emptyKey: "empty_view",
                    showWhenBadge: false
                )
            case .logbook:
                logbookSections
            case .trash:
                trashSections
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(store.tr(smartView.titleKey))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if smartView == .today {
                    Picker("", selection: $store.todayViewMode) {
                        Image(systemName: "checklist").tag(TodayViewMode.list)
                        Image(systemName: "clock.badge").tag(TodayViewMode.timeline)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 96)
                }

                if smartView == .logbook && !store.logbookTasks.isEmpty {
                    Button {
                        store.geminiInitialTab = .logbookReview
                        store.isGeminiSheetPresented = true
                    } label: {
                        Image(systemName: "sparkles")
                            .foregroundStyle(IOSPalette.accentBlue)
                    }
                }

                if smartView == .trash && (!store.trashedTasks.isEmpty || !store.trashedProjects.isEmpty) {
                    Button(role: .destructive) {
                        store.emptyAllTrash()
                    } label: {
                        Text(store.tr("trash_empty_btn"))
                    }
                }
            }
        }
        .refreshable {
            if smartView == .inbox {
                store.refreshGoogleTasks(silent: true)
                store.refreshAppleReminders(silent: true)
            }
            if smartView == .today || smartView == .upcoming {
                await store.refreshCalendarEvents()
            }
            store.syncNow()
        }
    }

    @ViewBuilder
    private var tagFilterStripIfNeeded: some View {
        if !store.sortedTags.isEmpty && smartView != .trash {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            store.selectedFilterTagId = nil
                        } label: {
                            Text(store.tr("settings_calendar_select_all"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(
                                        store.selectedFilterTagId == nil
                                            ? IOSPalette.accentBlue
                                            : Color.secondary.opacity(0.14)
                                    )
                                )
                                .foregroundStyle(store.selectedFilterTagId == nil ? .white : .primary)
                        }
                        .buttonStyle(.plain)

                        ForEach(store.sortedTags) { tag in
                            let selected = store.selectedFilterTagId == tag.id
                            Button {
                                store.selectedFilterTagId = selected ? nil : tag.id
                            } label: {
                                Text("#\(tag.title)")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(
                                            selected
                                                ? IOSPalette.accentBlue
                                                : Color.secondary.opacity(0.14)
                                        )
                                    )
                                    .foregroundStyle(selected ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
        }
    }

    // MARK: - Inbox (with Google Tasks & Apple Reminders Capture Bridges)

    @ViewBuilder
    private var inboxSections: some View {
        if !store.appleReminderCandidates.isEmpty {
            Section {
                ForEach(store.appleReminderCandidates) { candidate in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.title)
                                .font(.system(size: 15, weight: .medium))
                            if !candidate.notes.isEmpty {
                                Text(candidate.notes)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer()
                        Button(store.tr("v38_gtasks_import_one_btn")) {
                            IOSHaptics.lightTap()
                            store.importAppleReminder(candidate)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.dismissAppleReminderCandidate(candidate)
                        } label: {
                            Label(store.tr("action_delete"), systemImage: "xmark")
                        }
                    }
                }
            } header: {
                HStack {
                    Text(store.trf("v39_reminders_inbox_banner_title", store.appleReminderCandidates.count))
                    Spacer()
                    Button(store.tr("v38_gtasks_import_all_btn")) {
                        store.importAllAppleReminders()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }

        if !store.googleTaskCandidates.isEmpty {
            Section {
                ForEach(store.googleTaskCandidates) { candidate in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.title)
                                .font(.system(size: 15, weight: .medium))
                            if !candidate.notes.isEmpty {
                                Text(candidate.notes)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer()
                        Button(store.tr("v38_gtasks_import_one_btn")) {
                            IOSHaptics.lightTap()
                            store.importGoogleTask(candidate)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.dismissGoogleTaskCandidate(candidate)
                        } label: {
                            Label(store.tr("action_delete"), systemImage: "xmark")
                        }
                    }
                }
            } header: {
                HStack {
                    Text(store.trf("v38_gtasks_inbox_banner_title", store.googleTaskCandidates.count))
                    Spacer()
                    Button(store.tr("v38_gtasks_import_all_btn")) {
                        store.importAllGoogleTasks()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }

        flatOpenTasksSection(
            tasks: store.filterTasksByActiveTag(store.inboxTasks),
            emptyKey: "empty_inbox",
            showWhenBadge: true
        )
    }

    // MARK: - Today (List + Interactive Timeblocking Timeline + Evening)

    @ViewBuilder
    private var todaySections: some View {
        let dayTasks = store.filterTasksByActiveTag(store.todayDaytimeTasks)
        let eveningTasks = store.filterTasksByActiveTag(store.thisEveningTasks)
        let todayEpoch = DateEpochConverter.epochDay(for: Date())
        let todayEvents = store.calendarEventsForEpochDay(
            todayEpoch,
            hasScheduledTasksOnDay: !dayTasks.isEmpty || !eveningTasks.isEmpty,
            upcomingOnly: false
        )

        if let cap = store.todayCapacitySummary() {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .foregroundStyle(cap.freeMinutes < 0 ? IOSPalette.deadlineRed : IOSPalette.accentBlue)
                    Text(cap.pillText)
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Button {
                        store.geminiInitialTab = .planMyDay
                        store.isGeminiSheetPresented = true
                    } label: {
                        Label("AI", systemImage: "sparkles")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }

        if store.todayViewMode == .timeline {
            todayTimelineSection(tasks: dayTasks + eveningTasks, events: todayEvents)
        } else {
            if !todayEvents.isEmpty {
                Section {
                    ForEach(todayEvents) { ev in
                        calendarEventRow(ev)
                    }
                }
            }

            if dayTasks.isEmpty && eveningTasks.isEmpty {
                Section {
                    Text(store.tr("empty_today"))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                }
            } else {
                let pinned = dayTasks.filter(\.isPinned)
                let unpinned = dayTasks.filter { !$0.isPinned }

                if !pinned.isEmpty {
                    Section(store.tr("v25_pinned_badge")) {
                        ForEach(pinned) { task in
                            IOSTaskRowView(
                                store: store,
                                task: task,
                                isSelectedInInspector: selectedInspectorTaskId == task.id,
                                onTap: { onSelectTask(task) }
                            )
                        }
                    }
                }

                if store.preferences.groupTodayByProjectOrArea {
                    groupedTodaySections(tasks: unpinned)
                } else if !unpinned.isEmpty {
                    Section(store.tr("view_today")) {
                        ForEach(unpinned) { task in
                            IOSTaskRowView(
                                store: store,
                                task: task,
                                isSelectedInInspector: selectedInspectorTaskId == task.id,
                                onTap: { onSelectTask(task) }
                            )
                        }
                    }
                }

                if !eveningTasks.isEmpty {
                    Section {
                        ForEach(eveningTasks) { task in
                            IOSTaskRowView(
                                store: store,
                                task: task,
                                isSelectedInInspector: selectedInspectorTaskId == task.id,
                                onTap: { onSelectTask(task) }
                            )
                        }
                    } header: {
                        Label(store.tr("view_this_evening"), systemImage: "moon.stars.fill")
                            .foregroundStyle(IOSPalette.eveningIndigo)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func groupedTodaySections(tasks: [TaskItem]) -> some View {
        let general = tasks.filter { $0.projectId == nil && $0.areaId == nil }
        if !general.isEmpty {
            Section(store.tr("view_today")) {
                ForEach(general) { task in
                    IOSTaskRowView(store: store, task: task, showProjectSubtitle: false, onTap: { onSelectTask(task) })
                }
            }
        }
        ForEach(store.projects) { proj in
            let matches = tasks.filter { $0.projectId == proj.id }
            if !matches.isEmpty {
                Section {
                    ForEach(matches) { task in
                        IOSTaskRowView(store: store, task: task, showProjectSubtitle: false, onTap: { onSelectTask(task) })
                    }
                } header: {
                    Button {
                        onNavigateToProject(proj.id)
                    } label: {
                        HStack(spacing: 6) {
                            IOSProjectProgressRing(progress: proj.progress, size: 13)
                            Text(proj.title)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                        }
                    }
                }
            }
        }
        ForEach(store.areas) { area in
            let matches = tasks.filter { $0.projectId == nil && $0.areaId == area.id }
            if !matches.isEmpty {
                Section(area.title) {
                    ForEach(matches) { task in
                        IOSTaskRowView(store: store, task: task, showProjectSubtitle: false, onTap: { onSelectTask(task) })
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func todayTimelineSection(tasks: [TaskItem], events: [CalendarEventItem]) -> some View {
        let scheduled = tasks
            .filter { $0.scheduledStartMinutes != nil }
            .sorted { ($0.scheduledStartMinutes ?? 0) < ($1.scheduledStartMinutes ?? 0) }
        let unscheduled = tasks.filter { $0.scheduledStartMinutes == nil }

        if !events.isEmpty {
            Section {
                ForEach(events) { ev in
                    calendarEventRow(ev)
                }
            }
        }

        Section(store.tr("v2_timeline_view")) {
            if scheduled.isEmpty {
                Text(store.tr("v31_gemini_plan_day_empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(scheduled) { task in
                    HStack(spacing: 10) {
                        if let start = task.scheduledStartMinutes {
                            Text(TaskItem.formatMinutesOfDay(start))
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundStyle(IOSPalette.accentBlue)
                                .frame(width: 48, alignment: .leading)
                        }
                        IOSTaskRowView(store: store, task: task, onTap: { onSelectTask(task) })

                        Menu {
                            Button("-15m") { store.shiftTaskTimeblock(task, deltaMinutes: -15) }
                            Button("+15m") { store.shiftTaskTimeblock(task, deltaMinutes: 15) }
                            Button("+30m") { store.shiftTaskTimeblock(task, deltaMinutes: 30) }
                            Button("+1h") { store.shiftTaskTimeblock(task, deltaMinutes: 60) }
                            Divider()
                            Button(role: .destructive) {
                                store.setTaskTimeblock(task.id, startMinutes: nil, durationMinutes: task.durationMinutes)
                            } label: {
                                Text(store.tr("action_clear"))
                            }
                        } label: {
                            Image(systemName: "clock.arrow.2.circlepath")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }

        if !unscheduled.isEmpty {
            Section(store.tr("v30_roadmap_unscheduled_section")) {
                ForEach(unscheduled) { task in
                    HStack {
                        IOSTaskRowView(store: store, task: task, onTap: { onSelectTask(task) })
                        Button {
                            let nowComps = Calendar.current.dateComponents([.hour, .minute], from: Date())
                            let rawNow = (nowComps.hour ?? 9) * 60 + (nowComps.minute ?? 0)
                            let rounded = ((rawNow + 14) / 15) * 15
                            store.setTaskTimeblock(task.id, startMinutes: min(1380, rounded), durationMinutes: task.effectiveDurationMinutes)
                        } label: {
                            Image(systemName: "clock.badge.plus")
                                .foregroundStyle(IOSPalette.accentBlue)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Upcoming

    @ViewBuilder
    private var upcomingSections: some View {
        let filtered = store.filterTasksByActiveTag(store.upcomingTasks)
        let grouped = Dictionary(grouping: filtered) { task -> Int in
            if let wm = task.whenDate {
                return DateEpochConverter.epochDay(forMillis: wm)
            }
            return DateEpochConverter.epochDay(for: Date()) + 1
        }
        let sortedDays = grouped.keys.sorted()

        if sortedDays.isEmpty {
            Section {
                Text(store.tr("empty_view"))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }
        } else {
            ForEach(sortedDays, id: \.self) { day in
                let dayDate = DateEpochConverter.date(fromEpochDay: day)
                let dayTasks = grouped[day] ?? []
                let dayEvents = store.calendarEventsForEpochDay(
                    day,
                    hasScheduledTasksOnDay: !dayTasks.isEmpty,
                    upcomingOnly: true
                )
                Section(Self.upcomingDayTitle(dayDate, locale: store.preferences.language.locale)) {
                    ForEach(dayEvents) { ev in
                        calendarEventRow(ev)
                    }
                    ForEach(dayTasks) { task in
                        IOSTaskRowView(store: store, task: task, onTap: { onSelectTask(task) })
                    }
                }
            }
        }
    }

    // MARK: - Logbook & Trash

    @ViewBuilder
    private var logbookSections: some View {
        let tasks = store.filterTasksByActiveTag(store.logbookTasks)
        if tasks.isEmpty {
            Section {
                Text(store.tr("empty_view"))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }
        } else {
            Section {
                ForEach(tasks) { task in
                    IOSTaskRowView(store: store, task: task, onTap: { onSelectTask(task) })
                }
            }
        }
    }

    @ViewBuilder
    private var trashSections: some View {
        if store.trashedProjects.isEmpty && store.trashedTasks.isEmpty {
            Section {
                Text(store.tr("trash_empty_state"))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }
        } else {
            if !store.trashedProjects.isEmpty {
                Section(store.tr("entity_projects")) {
                    ForEach(store.trashedProjects) { proj in
                        HStack {
                            Text(proj.title)
                                .font(.system(size: 15.5, weight: .medium))
                            Spacer()
                            Button(store.tr("trash_restore_btn")) {
                                store.restoreTrashedProject(proj)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.permanentlyDeleteProject(proj)
                            } label: {
                                Label(store.tr("trash_delete_forever_btn"), systemImage: "trash.slash")
                            }
                        }
                    }
                }
            }

            if !store.trashedTasks.isEmpty {
                Section(store.tr("entity_todos")) {
                    ForEach(store.trashedTasks) { task in
                        HStack {
                            Text(task.title.isEmpty ? store.tr("macos_untitled_todo") : task.title)
                                .font(.system(size: 15.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(store.tr("trash_restore_btn")) {
                                store.restoreTrashedTask(task.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.permanentlyDeleteTask(task.id)
                            } label: {
                                Label(store.tr("trash_delete_forever_btn"), systemImage: "trash.slash")
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func flatOpenTasksSection(tasks: [TaskItem], emptyKey: String, showWhenBadge: Bool) -> some View {
        if tasks.isEmpty {
            Section {
                Text(store.tr(emptyKey))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }
        } else {
            Section {
                ForEach(tasks) { task in
                    IOSTaskRowView(
                        store: store,
                        task: task,
                        showWhenBadge: showWhenBadge,
                        isSelectedInInspector: selectedInspectorTaskId == task.id,
                        onTap: { onSelectTask(task) }
                    )
                }
            }
        }
    }

    private func calendarEventRow(_ event: CalendarEventItem) -> some View {
        Button {
            AppleCalendarService.shared.openEventInAppleCalendar(event)
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(IOSPalette.colorFromHex(event.colorHex))
                    .frame(width: 4, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(event.isAllDay ? event.calendarDisplayName : "\(Self.eventTimeRange(event)) · \(event.calendarDisplayName)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.forward.app")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }

    private static func eventTimeRange(_ event: CalendarEventItem) -> String {
        let df = DateFormatter()
        df.dateStyle = .none
        df.timeStyle = .short
        let start = df.string(from: DateEpochConverter.date(fromMillis: event.startMillis))
        let end = df.string(from: DateEpochConverter.date(fromMillis: event.endMillis))
        return "\(start)–\(end)"
    }

    private static func upcomingDayTitle(_ date: Date, locale: Locale) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.setLocalizedDateFormatFromTemplate("EEEE, d MMM")
        return df.string(from: date)
    }
}

// MARK: - Area & Custom Perspective Detail Views

struct IOSAreaDetailView: View {
    @ObservedObject var store: ThingsbookStore
    let areaId: String
    let onSelectTask: (TaskItem) -> Void
    let onSelectProject: (String) -> Void

    var body: some View {
        let area = store.area(byId: areaId)
        let areaProjects = store.projectsForArea(areaId)
        let looseTasks = store.looseTasksForArea(areaId)

        List {
            if !areaProjects.isEmpty {
                Section(store.tr("entity_projects")) {
                    ForEach(areaProjects) { project in
                        Button {
                            onSelectProject(project.id)
                        } label: {
                            HStack(spacing: 11) {
                                IOSProjectProgressRing(
                                    progress: project.progress,
                                    inProgressFraction: project.inProgressProgress,
                                    size: 19
                                )
                                Text(project.title)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                let openCount = max(0, project.totalTaskCount - project.completedTaskCount)
                                if openCount > 0 {
                                    Text("\(openCount)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }

            Section(store.tr("entity_todos")) {
                if looseTasks.isEmpty {
                    Text(store.tr("empty_view"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(looseTasks) { task in
                        IOSTaskRowView(
                            store: store,
                            task: task,
                            showProjectSubtitle: false,
                            showWhenBadge: true,
                            onTap: { onSelectTask(task) }
                        )
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(area?.title ?? store.tr("entity_area"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        store.newProjectDefaultAreaId = areaId
                        store.isNewProjectSheetPresented = true
                    } label: {
                        Label(store.tr("entity_new_project"), systemImage: "plus.circle")
                    }
                    if let area {
                        Button {
                            store.editingArea = area
                        } label: {
                            Label(store.tr("areas_rename_label"), systemImage: "pencil")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }
}

struct IOSPerspectiveDetailView: View {
    @ObservedObject var store: ThingsbookStore
    let perspectiveId: String
    let onSelectTask: (TaskItem) -> Void

    var body: some View {
        let persp = store.perspective(byId: perspectiveId)
        let tasks = persp.map { store.tasksForPerspective($0) } ?? []

        List {
            if tasks.isEmpty {
                Section {
                    Text(store.tr("empty_view"))
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(tasks) { task in
                        IOSTaskRowView(
                            store: store,
                            task: task,
                            showProjectSubtitle: true,
                            showWhenBadge: true,
                            onTap: { onSelectTask(task) }
                        )
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(persp?.title ?? store.tr("v30_perspectives_section"))
        .toolbar {
            if let persp {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.editingPerspective = persp
                        store.isPerspectiveEditorPresented = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
            }
        }
    }
}
