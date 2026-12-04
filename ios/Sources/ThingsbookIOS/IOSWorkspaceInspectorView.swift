import PhotosUI
import SwiftUI
import ThingsbookCore
import UIKit
import UniformTypeIdentifiers

struct IOSWorkspaceInspectorView: View {
    @ObservedObject var store: ThingsbookStore
    @Binding var selectedInspectorTaskId: String?
    var onCloseInspector: (() -> Void)? = nil

    private var activeTask: TaskItem? {
        guard let tid = selectedInspectorTaskId else { return nil }
        return store.taskIncludingTrash(byId: tid)
    }

    var body: some View {
        VStack(spacing: 0) {
            inspectorHeaderBar

            Divider()

            if let task = activeTask {
                IOSInlineInspectorTaskEditor(
                    store: store,
                    task: task,
                    onClearSelection: {
                        withAnimation(.snappy(duration: 0.2)) {
                            selectedInspectorTaskId = nil
                        }
                    }
                )
                .id(task.id)
            } else {
                overviewDashboardScrollView
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var inspectorHeaderBar: some View {
        HStack(spacing: 10) {
            Image(systemName: activeTask != nil ? "slider.horizontal.3" : "chart.bar.doc.horizontal")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(IOSPalette.accentBlue)

            Text(activeTask != nil ? store.tr("entity_todo") : store.tr("v30_inspector_overview_title"))
                .font(.system(size: 15.5, weight: .bold))
                .lineLimit(1)

            Spacer()

            if activeTask != nil {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedInspectorTaskId = nil
                    }
                } label: {
                    Label(store.tr("v30_inspector_overview_title"), systemImage: "chevron.backward")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            }

            if let onCloseInspector {
                Button(action: onCloseInspector) {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }

    // MARK: - Overview Dashboard (No Task Selected)

    private var overviewDashboardScrollView: some View {
        let forecast = store.sevenDayWorkloadForecast(daysCount: 7)
        let upcomingDeadlines = store.allOpenTasks
            .filter { !$0.isDeleted && ($0.deadline != nil || $0.isMilestone) }
            .sorted { lhs, rhs in
                let lDay = lhs.deadline ?? lhs.whenDate ?? Int64.max
                let rDay = rhs.deadline ?? rhs.whenDate ?? Int64.max
                return lDay < rDay
            }
            .prefix(8)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Today Capacity Card
                if let cap = store.todayCapacitySummary() {
                    let totalMins = max(60, store.preferences.workdayEndMinutes - store.preferences.workdayStartMinutes)
                    let ratio = min(1.0, max(0.0, Double(cap.plannedMinutes) / Double(totalMins)))
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(store.tr("view_today"), systemImage: "sun.max.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(IOSPalette.todayStar)
                            Spacer()
                            Button {
                                store.geminiInitialTab = .planMyDay
                                store.isGeminiSheetPresented = true
                            } label: {
                                Label("AI", systemImage: "sparkles")
                                    .font(.caption.weight(.bold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        Text(cap.pillText)
                            .font(.system(size: 13.5, weight: .semibold))

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.secondary.opacity(0.16))
                                Capsule()
                                    .fill(cap.freeMinutes < 0 ? IOSPalette.deadlineRed : IOSPalette.accentBlue)
                                    .frame(width: max(6, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 8)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    )
                }

                // 2. 7-Day Workload Forecast Chart
                if !forecast.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(store.tr("v31_settings_workday_hours"))
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.secondary)

                        HStack(alignment: .bottom, spacing: 8) {
                            let todayEpoch = DateEpochConverter.epochDay(for: Date())
                            ForEach(forecast) { day in
                                let cap = max(60, day.totalWorkdayMinutes)
                                let fillRatio = min(1.0, max(0.06, Double(day.totalUsedMinutes) / Double(cap)))
                                let isOverloaded = day.overloadedByMinutes > 0
                                let isToday = day.epochDay == todayEpoch

                                Button {
                                    IOSHaptics.selectionChanged()
                                    store.jumpToWorkloadDay(epochDay: day.epochDay, isToday: isToday)
                                } label: {
                                    VStack(spacing: 5) {
                                        Text(day.totalUsedMinutes > 0 ? TaskItem.formatCompactDuration(day.totalUsedMinutes) : "—")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(isOverloaded ? IOSPalette.deadlineRed : .secondary)
                                            .lineLimit(1)

                                        ZStack(alignment: .bottom) {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(Color.secondary.opacity(0.12))
                                                .frame(height: 68)

                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(
                                                    isOverloaded
                                                        ? IOSPalette.deadlineRed
                                                        : (isToday ? IOSPalette.todayStar : IOSPalette.accentBlue)
                                                )
                                                .frame(height: max(5, 68 * fillRatio))
                                        }

                                        Text(Self.shortWeekday(epochDay: day.epochDay, locale: store.preferences.language.locale))
                                            .font(.system(size: 11, weight: isToday ? .bold : .medium))
                                            .foregroundStyle(isToday ? IOSPalette.todayStar : .primary)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                                .hoverEffect(.lift)
                            }
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    )
                }

                // 3. Upcoming Deadlines & Milestones
                VStack(alignment: .leading, spacing: 10) {
                    Text(store.tr("v30_inspector_upcoming_deadlines"))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.secondary)

                    if upcomingDeadlines.isEmpty {
                        Text(store.tr("empty_view"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(Array(upcomingDeadlines)) { task in
                            Button {
                                IOSHaptics.lightTap()
                                selectedInspectorTaskId = task.id
                            } label: {
                                HStack(spacing: 8) {
                                    if task.isMilestone {
                                        Text("◆")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(IOSPalette.milestoneViolet)
                                    } else {
                                        Image(systemName: "flag.fill")
                                            .font(.caption2)
                                            .foregroundStyle(IOSPalette.deadlineRed)
                                    }

                                    Text(task.title.isEmpty ? store.tr("macos_untitled_todo") : task.title)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer()

                                    if let dl = task.deadline ?? task.whenDate {
                                        Text(Self.shortDayMonth(millis: dl, locale: store.preferences.language.locale))
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .hoverEffect(.highlight)
                        }
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                )

                // 4. 7-Day Momentum & Weekly Review Shortcut
                HStack(spacing: 10) {
                    statMiniCard(
                        value: "\(store.completedTasksLast7DaysCount)",
                        label: store.tr("view_logbook"),
                        tint: IOSPalette.logbookGreen
                    )
                    statMiniCard(
                        value: TaskItem.formatHoursMinutes(store.logbookFocusedMinutesLast7Days),
                        label: store.tr("focus_timer_active_label"),
                        tint: IOSPalette.todayStar
                    )
                }

                if !store.stalledProjects.isEmpty {
                    Button {
                        store.isWeeklyReviewPresented = true
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.orange)
                            Text("\(store.tr("v2_weekly_review_title")) (\(store.stalledProjects.count))")
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                }
            }
            .padding(14)
        }
    }

    private func statMiniCard(value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }

    private static func shortWeekday(epochDay: Int, locale: Locale) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.dateFormat = "EE"
        return String(df.string(from: DateEpochConverter.date(fromEpochDay: epochDay)).prefix(2))
    }

    private static func shortDayMonth(millis: Int64, locale: Locale) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.setLocalizedDateFormatFromTemplate("d MMM")
        return df.string(from: DateEpochConverter.date(fromMillis: millis))
    }
}

// MARK: - Inline Side-by-Side Task Inspector Editor

private struct IOSInlineInspectorTaskEditor: View {
    @ObservedObject var store: ThingsbookStore
    let task: TaskItem
    let onClearSelection: () -> Void

    @State private var title: String
    @State private var notes: String
    @State private var newChecklistTitle = ""
    @State private var isMagicBusy = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isFileImporterOpen = false

    init(store: ThingsbookStore, task: TaskItem, onClearSelection: @escaping () -> Void) {
        self.store = store
        self.task = task
        self.onClearSelection = onClearSelection
        _title = State(initialValue: task.title)
        _notes = State(initialValue: task.notes)
    }

    var body: some View {
        let live = store.taskIncludingTrash(byId: task.id) ?? task
        let links = MarkdownNotesParser.extractDetectedLinks(from: notes)

        Form {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        IOSHaptics.taskCompleted()
                        store.toggleTaskCompletion(live)
                    } label: {
                        Image(systemName: live.status == .completed ? "checkmark.square.fill" : "square")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(live.status == .completed ? IOSPalette.accentBlue : .secondary)
                    }
                    .buttonStyle(.plain)

                    TextField(store.tr("macos_untitled_todo"), text: $title, axis: .vertical)
                        .font(.system(size: 16.5, weight: .semibold))
                        .onChange(of: title) { _, newValue in
                            var copy = store.taskIncludingTrash(byId: task.id) ?? live
                            if copy.title != newValue {
                                copy.title = newValue
                                store.updateTask(copy, recordScheduleUndo: false)
                            }
                        }
                }

                TextField(store.tr("entity_todo"), text: $notes, axis: .vertical)
                    .font(.system(size: 14.5))
                    .lineLimit(3...10)
                    .onChange(of: notes) { _, newValue in
                        var copy = store.taskIncludingTrash(byId: task.id) ?? live
                        if copy.notes != newValue {
                            copy.notes = newValue
                            store.updateTask(copy, recordScheduleUndo: false)
                        }
                    }

                if !links.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(links) { link in
                                Button {
                                    if let u = URL(string: link.targetUri) {
                                        UIApplication.shared.open(u)
                                    }
                                } label: {
                                    Label(link.displayLabel, systemImage: link.type.sfSymbol)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(IOSPalette.accentBlue.opacity(0.12)))
                                        .foregroundStyle(IOSPalette.accentBlue)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Section(store.tr("action_checklist")) {
                ForEach(live.checklistItems) { item in
                    HStack(spacing: 8) {
                        Button {
                            store.toggleChecklistItem(item)
                        } label: {
                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.isCompleted ? IOSPalette.accentBlue : .secondary)
                        }
                        .buttonStyle(.plain)

                        Text(item.title)
                            .font(.system(size: 14.5))
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)

                        Spacer()

                        Button(role: .destructive) {
                            store.deleteChecklistItem(item)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    TextField(store.tr("entity_checklist_item"), text: $newChecklistTitle)
                        .onSubmit(addStep)
                    Button(action: addStep) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(IOSPalette.accentBlue)
                    }
                    .disabled(newChecklistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Button {
                    isMagicBusy = true
                    let snapTitle = title
                    let snapNotes = notes
                    let lang = store.preferences.language
                    Task {
                        let steps = (try? await ThingsbookGeminiService.generateMagicChecklist(
                            taskTitle: snapTitle,
                            taskNotes: snapNotes,
                            lang: lang
                        )) ?? []
                        await MainActor.run {
                            for s in steps {
                                _ = store.addChecklistItem(taskId: live.id, title: s)
                            }
                            isMagicBusy = false
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isMagicBusy { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles") }
                        Text(store.tr("gemini_magic_breakdown"))
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(IOSPalette.accentBlue)
                }
                .disabled(isMagicBusy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Section(store.tr("action_when")) {
                Picker(store.tr("action_when"), selection: Binding(
                    get: { live.scheduleState },
                    set: { newState in
                        store.scheduleTasks([live.id], to: newState)
                    }
                )) {
                    Text(store.tr("view_inbox")).tag(ScheduleState.inbox)
                    Text(store.tr("view_today")).tag(ScheduleState.today)
                    Text(store.tr("view_this_evening")).tag(ScheduleState.thisEvening)
                    Text(store.tr("view_upcoming")).tag(ScheduleState.upcoming)
                    Text(store.tr("view_anytime")).tag(ScheduleState.anytime)
                    Text(store.tr("view_someday")).tag(ScheduleState.someday)
                }

                if live.scheduleState == .upcoming {
                    DatePicker(
                        store.tr("when_pick_date_title"),
                        selection: Binding(
                            get: { live.whenDate.map { DateEpochConverter.date(fromMillis: $0) } ?? Date() },
                            set: { newDate in
                                var copy = live
                                let newWhen = DateEpochConverter.startOfDayMillis(for: newDate)
                                copy.deadline = WhenScheduleResolver.reconcileDeadlineOnWhenChange(
                                    oldWhenMillis: copy.whenDate,
                                    oldDeadlineMillis: copy.deadline,
                                    newWhenMillis: newWhen,
                                    mode: WhenEndDateMode.normalized(store.preferences.whenEndDateMode)
                                )
                                copy.whenDate = newWhen
                                store.updateTask(copy)
                            }
                        ),
                        displayedComponents: .date
                    )
                }

                Toggle(store.tr("action_deadline"), isOn: Binding(
                    get: { live.deadline != nil },
                    set: { enabled in
                        var copy = live
                        copy.deadline = enabled ? DateEpochConverter.startOfDayMillis(for: Date()) : nil
                        store.updateTask(copy)
                    }
                ))

                if let dl = live.deadline {
                    DatePicker(
                        store.tr("action_deadline"),
                        selection: Binding(
                            get: { DateEpochConverter.date(fromMillis: dl) },
                            set: { newDl in
                                var copy = live
                                copy.deadline = DateEpochConverter.startOfDayMillis(for: newDl)
                                store.updateTask(copy)
                            }
                        ),
                        displayedComponents: .date
                    )
                }

                Picker(store.tr("v30_duration_label"), selection: Binding(
                    get: { live.durationMinutes ?? 0 },
                    set: { mins in
                        store.setTaskStandaloneDuration(live.id, durationMinutes: mins == 0 ? nil : mins)
                    }
                )) {
                    Text(store.tr("action_clear")).tag(0)
                    ForEach(TaskItem.standaloneDurationPresets, id: \.self) { m in
                        Text(TaskItem.formatCompactDuration(m)).tag(m)
                    }
                }
            }

            Section(store.tr("action_move")) {
                Picker(store.tr("entity_project"), selection: Binding(
                    get: { live.projectId ?? "" },
                    set: { newPid in
                        var copy = live
                        copy.projectId = newPid.isEmpty ? nil : newPid
                        copy.headingId = nil
                        if !newPid.isEmpty {
                            copy.areaId = nil
                            if copy.scheduleState == .inbox { copy.scheduleState = .anytime }
                        }
                        store.updateTask(copy)
                    }
                )) {
                    Text("—").tag("")
                    ForEach(store.projects) { proj in
                        Text(proj.title).tag(proj.id)
                    }
                }

                Toggle(store.tr("v33_in_progress_badge"), isOn: Binding(
                    get: { live.isInProgress },
                    set: { _ in store.toggleTaskInProgress(live) }
                ))
                Toggle(store.tr("v25_pinned_badge"), isOn: Binding(
                    get: { live.isPinned },
                    set: { store.setTasksPinned([live.id], isPinned: $0) }
                ))
                Toggle(store.tr("v30_milestone_label"), isOn: Binding(
                    get: { live.isMilestone },
                    set: { store.setTasksMilestone([live.id], isMilestone: $0) }
                ))
            }

            Section(store.tr("action_attach_file")) {
                let activeAtts = live.attachments.filter { !$0.isDeleted }
                ForEach(activeAtts) { att in
                    HStack {
                        Text(att.fileName).font(.subheadline).lineLimit(1)
                        Spacer()
                        Button {
                            store.presentAttachmentPreview(att, in: activeAtts)
                        } label: {
                            Image(systemName: "eye")
                        }
                        .buttonStyle(.borderless)
                        Button(role: .destructive) {
                            store.removeAttachment(att)
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                }

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label(store.tr("action_take_photo"), systemImage: "photo")
                }

                Button {
                    isFileImporterOpen = true
                } label: {
                    Label(store.tr("action_attach_file"), systemImage: "paperclip")
                }
            }

            Section {
                Button {
                    store.startFocusTimer(for: live)
                } label: {
                    Label(store.tr("action_focus_timer"), systemImage: "timer")
                }

                Button(role: .destructive) {
                    store.deleteTask(live)
                    onClearSelection()
                } label: {
                    Label(store.tr("action_delete"), systemImage: "trash")
                }
            }
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let raw = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        store.attachRawData(
                            raw,
                            fileName: "Photo-\(Int(Date().timeIntervalSince1970)).jpg",
                            mimeType: "image/jpeg",
                            taskId: live.id
                        )
                        selectedPhotoItem = nil
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $isFileImporterOpen,
            allowedContentTypes: [.image, .pdf, .item],
            allowsMultipleSelection: true
        ) { res in
            if case .success(let urls) = res {
                store.attachDroppedURLs(urls, taskId: live.id)
            }
        }
    }

    private func addStep() {
        let clean = newChecklistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        _ = store.addChecklistItem(taskId: task.id, title: clean)
        newChecklistTitle = ""
    }
}
