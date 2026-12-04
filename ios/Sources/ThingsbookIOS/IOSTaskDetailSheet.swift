import PhotosUI
import SwiftUI
import ThingsbookCore
import UIKit
import UniformTypeIdentifiers

struct IOSTaskDetailSheet: View {
    @ObservedObject var store: ThingsbookStore
    let initialTask: TaskItem
    @Environment(\.dismiss) private var dismiss

    @State private var draft: TaskItem
    @State private var selectedTagIds: Set<String>
    @State private var newChecklistTitle = ""
    @State private var isMagicBreakdownBusy = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isFileImporterOpen = false

    @State private var hasWhenDatePicker = false
    @State private var pickedWhenDate: Date = Date()
    @State private var hasDeadlineDate = false
    @State private var pickedDeadlineDate: Date = Date()
    @State private var hasReminder = false
    @State private var pickedReminderDate: Date = Date()
    @State private var hasTimeblock = false
    @State private var pickedTimeblockDate: Date = Date()

    init(store: ThingsbookStore, initialTask: TaskItem) {
        self.store = store
        let fresh = store.taskIncludingTrash(byId: initialTask.id) ?? initialTask
        self.initialTask = fresh
        _draft = State(initialValue: fresh)
        _selectedTagIds = State(initialValue: Set(fresh.tagIds))
        _hasWhenDatePicker = State(initialValue: fresh.scheduleState == .upcoming && fresh.whenDate != nil)
        _pickedWhenDate = State(initialValue: fresh.whenDate.map { DateEpochConverter.date(fromMillis: $0) } ?? Date())
        _hasDeadlineDate = State(initialValue: fresh.deadline != nil)
        _pickedDeadlineDate = State(initialValue: fresh.deadline.map { DateEpochConverter.date(fromMillis: $0) } ?? Date())
        _hasReminder = State(initialValue: fresh.reminderTime != nil)
        _pickedReminderDate = State(initialValue: fresh.reminderTime.map { DateEpochConverter.date(fromMillis: $0) } ?? Date().addingTimeInterval(3600))
        _hasTimeblock = State(initialValue: fresh.scheduledStartMinutes != nil)
        let sod = Calendar.current.startOfDay(for: Date())
        let startMins = fresh.scheduledStartMinutes ?? 540
        _pickedTimeblockDate = State(initialValue: Calendar.current.date(byAdding: .minute, value: startMins, to: sod) ?? Date())
    }

    var body: some View {
        let liveTask = store.taskIncludingTrash(byId: draft.id) ?? draft
        let detectedLinks = MarkdownNotesParser.extractDetectedLinks(from: draft.notes)

        NavigationStack {
            Form {
                // 1. Title & Notes
                Section {
                    HStack(spacing: 10) {
                        Button {
                            IOSHaptics.taskCompleted()
                            draft.status = (draft.status == .completed) ? .open : .completed
                            commitSave()
                        } label: {
                            Image(systemName: draft.status == .completed ? "checkmark.square.fill" : "square")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(draft.status == .completed ? IOSPalette.accentBlue : .secondary)
                        }
                        .buttonStyle(.plain)

                        TextField(store.tr("macos_untitled_todo"), text: $draft.title, axis: .vertical)
                            .font(.system(size: 18, weight: .semibold))
                    }

                    TextField(store.tr("entity_todo"), text: $draft.notes, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(3...10)

                    if !detectedLinks.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(detectedLinks) { link in
                                    Button {
                                        if let url = URL(string: link.targetUri) {
                                            UIApplication.shared.open(url)
                                        }
                                    } label: {
                                        Label(link.displayLabel, systemImage: link.type.sfSymbol)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Capsule().fill(IOSPalette.accentBlue.opacity(0.12)))
                                            .foregroundStyle(IOSPalette.accentBlue)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                // 2. Checklist + Gemini Magic Breakdown
                Section {
                    ForEach(liveTask.checklistItems) { item in
                        HStack(spacing: 10) {
                            Button {
                                IOSHaptics.lightTap()
                                store.toggleChecklistItem(item)
                            } label: {
                                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.isCompleted ? IOSPalette.accentBlue : .secondary)
                            }
                            .buttonStyle(.plain)

                            Text(item.title)
                                .font(.system(size: 15))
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

                    HStack(spacing: 8) {
                        TextField(store.tr("entity_checklist_item"), text: $newChecklistTitle)
                            .onSubmit(appendChecklistItem)
                        Button {
                            appendChecklistItem()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(IOSPalette.accentBlue)
                        }
                        .disabled(newChecklistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button {
                        runMagicBreakdown()
                    } label: {
                        HStack(spacing: 8) {
                            if isMagicBreakdownBusy {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(store.tr("gemini_magic_breakdown"))
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(IOSPalette.accentBlue)
                    }
                    .disabled(isMagicBreakdownBusy || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text(store.tr("action_checklist"))
                }

                // 3. When, End Date / Deadline, Reminder, Timeblock & Repeat
                Section(store.tr("action_when")) {
                    Picker(store.tr("action_when"), selection: Binding(
                        get: { draft.scheduleState },
                        set: { newState in
                            applyWhenStateChange(newState)
                        }
                    )) {
                        Text(store.tr("view_inbox")).tag(ScheduleState.inbox)
                        Text(store.tr("view_today")).tag(ScheduleState.today)
                        Text(store.tr("view_this_evening")).tag(ScheduleState.thisEvening)
                        Text(store.tr("view_upcoming")).tag(ScheduleState.upcoming)
                        Text(store.tr("view_anytime")).tag(ScheduleState.anytime)
                        Text(store.tr("view_someday")).tag(ScheduleState.someday)
                    }

                    if draft.scheduleState == .upcoming {
                        DatePicker(
                            store.tr("when_pick_date_title"),
                            selection: Binding(
                                get: { pickedWhenDate },
                                set: { newDate in
                                    pickedWhenDate = newDate
                                    let newWhenMs = DateEpochConverter.startOfDayMillis(for: newDate)
                                    let currentDeadline = hasDeadlineDate ? DateEpochConverter.startOfDayMillis(for: pickedDeadlineDate) : nil
                                    let resolved = WhenScheduleResolver.resolve(
                                        previousScheduleState: draft.scheduleState,
                                        previousWhenMillis: draft.whenDate,
                                        previousDeadlineMillis: currentDeadline,
                                        newScheduleState: .upcoming,
                                        newWhenMillis: newWhenMs,
                                        mode: WhenEndDateMode.normalized(store.preferences.whenEndDateMode)
                                    )
                                    draft.whenDate = resolved.whenMillis
                                    draft.deadline = resolved.deadlineMillis
                                    if let updatedDl = resolved.deadlineMillis {
                                        hasDeadlineDate = true
                                        pickedDeadlineDate = DateEpochConverter.date(fromMillis: updatedDl)
                                    }
                                }
                            ),
                            displayedComponents: .date
                        )
                    }

                    Toggle(store.tr("action_deadline"), isOn: $hasDeadlineDate)
                    if hasDeadlineDate {
                        DatePicker(
                            store.tr("action_deadline"),
                            selection: $pickedDeadlineDate,
                            displayedComponents: .date
                        )
                    }

                    Toggle(store.tr("action_reminder"), isOn: $hasReminder)
                    if hasReminder {
                        DatePicker(
                            store.tr("when_task_reminder_title"),
                            selection: $pickedReminderDate,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    }

                    Toggle(store.tr("v2_timeline_view"), isOn: $hasTimeblock)
                    if hasTimeblock {
                        DatePicker(
                            store.tr("v2_timeline_view"),
                            selection: $pickedTimeblockDate,
                            displayedComponents: .hourAndMinute
                        )
                    }

                    Picker(store.tr("v30_duration_label"), selection: Binding(
                        get: { draft.durationMinutes ?? 0 },
                        set: { draft.durationMinutes = $0 == 0 ? nil : $0 }
                    )) {
                        Text(store.tr("action_clear")).tag(0)
                        ForEach(TaskItem.standaloneDurationPresets, id: \.self) { mins in
                            Text(TaskItem.formatCompactDuration(mins)).tag(mins)
                        }
                    }

                    Menu {
                        Button(store.tr("action_clear")) {
                            draft.recurrenceRule = nil
                        }
                        Button(RecurrenceRule(interval: 1, unit: .days).formatShortLabel(locale: store.preferences.language.locale)) {
                            draft.recurrenceRule = RecurrenceRule(interval: 1, unit: .days)
                        }
                        Button(RecurrenceRule(interval: 1, unit: .weeks).formatShortLabel(locale: store.preferences.language.locale)) {
                            draft.recurrenceRule = RecurrenceRule(interval: 1, unit: .weeks)
                        }
                        Button(RecurrenceRule(interval: 1, unit: .months).formatShortLabel(locale: store.preferences.language.locale)) {
                            draft.recurrenceRule = RecurrenceRule(interval: 1, unit: .months)
                        }
                        Button(RecurrenceRule(interval: 1, unit: .years).formatShortLabel(locale: store.preferences.language.locale)) {
                            draft.recurrenceRule = RecurrenceRule(interval: 1, unit: .years)
                        }
                    } label: {
                        HStack {
                            Text(store.tr("action_repeat"))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(draft.recurrenceRule?.formatShortLabel(locale: store.preferences.language.locale) ?? store.tr("action_clear"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // 4. Organization (Project, Phase, Area, Categories, Flags)
                Section(store.tr("action_move")) {
                    Picker(store.tr("entity_project"), selection: Binding(
                        get: { draft.projectId ?? "" },
                        set: { newPid in
                            draft.projectId = newPid.isEmpty ? nil : newPid
                            draft.headingId = nil
                            if !newPid.isEmpty {
                                draft.areaId = nil
                                if draft.scheduleState == .inbox {
                                    draft.scheduleState = .anytime
                                }
                            }
                        }
                    )) {
                        Text("—").tag("")
                        ForEach(store.projects) { proj in
                            Text(proj.title).tag(proj.id)
                        }
                    }

                    if let pid = draft.projectId {
                        let headings = (store.headingsByProject[pid] ?? []).filter { !$0.isDeleted && !$0.isArchived }
                        if !headings.isEmpty {
                            Picker(store.tr("entity_heading"), selection: Binding(
                                get: { draft.headingId ?? "" },
                                set: { draft.headingId = $0.isEmpty ? nil : $0 }
                            )) {
                                Text(store.tr("v30_board_ungrouped_column")).tag("")
                                ForEach(headings) { h in
                                    Text(h.title).tag(h.id)
                                }
                            }
                        }
                    } else if !store.areas.isEmpty {
                        Picker(store.tr("entity_area"), selection: Binding(
                            get: { draft.areaId ?? "" },
                            set: { newAid in
                                draft.areaId = newAid.isEmpty ? nil : newAid
                                if !newAid.isEmpty && draft.scheduleState == .inbox {
                                    draft.scheduleState = .anytime
                                }
                            }
                        )) {
                            Text("—").tag("")
                            ForEach(store.areas) { area in
                                Text(area.title).tag(area.id)
                            }
                        }
                    }

                    Toggle(store.tr("v33_in_progress_badge"), isOn: $draft.isInProgress)
                    Toggle(store.tr("v25_pinned_badge"), isOn: $draft.isPinned)
                    Toggle(store.tr("v30_milestone_label"), isOn: $draft.isMilestone)
                    Toggle(store.tr("v37_private_badge"), isOn: $draft.isPrivate)
                }

                // 5. Categories (Tags)
                if !store.sortedTags.isEmpty {
                    Section(store.tr("entity_tags")) {
                        ForEach(store.sortedTags) { tag in
                            let selected = selectedTagIds.contains(tag.id)
                            Button {
                                if selected {
                                    selectedTagIds.remove(tag.id)
                                } else {
                                    selectedTagIds.insert(tag.id)
                                }
                            } label: {
                                HStack {
                                    Text("#\(tag.title)")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(IOSPalette.accentBlue)
                                    }
                                }
                            }
                        }
                    }
                }

                // 6. Attachments (Photos + Files + Quick Look)
                Section(store.tr("action_attach_file")) {
                    let activeAtts = liveTask.attachments.filter { !$0.isDeleted }
                    ForEach(activeAtts) { att in
                        HStack(spacing: 10) {
                            if att.isImage,
                               let url = store.database.resolveAttachmentURL(att),
                               let data = try? Data(contentsOf: url),
                               let uiImg = UIImage(data: data) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 42, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            } else {
                                Image(systemName: att.isPdf ? "doc.richtext.fill" : "doc.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(IOSPalette.accentBlue)
                                    .frame(width: 42, height: 42)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(att.fileName)
                                    .font(.system(size: 14, weight: .medium))
                                    .lineLimit(1)
                                Text(att.formattedSize)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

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
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label(store.tr("action_take_photo"), systemImage: "photo.on.rectangle.angled")
                    }

                    Button {
                        isFileImporterOpen = true
                    } label: {
                        Label(store.tr("action_attach_file"), systemImage: "paperclip")
                    }
                }

                // 7. Focus Timer & Delete
                Section {
                    Button {
                        commitSave()
                        store.startFocusTimer(for: draft)
                        dismiss()
                    } label: {
                        Label(store.tr("action_focus_timer"), systemImage: "timer")
                    }

                    Button(role: .destructive) {
                        store.deleteTask(draft)
                        dismiss()
                    } label: {
                        Label(store.tr("action_delete"), systemImage: "trash")
                    }
                }
            }
            .navigationTitle(store.tr("entity_todo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("action_done")) {
                        commitSave()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let rawData = try? await item.loadTransferable(type: Data.self) {
                        await MainActor.run {
                            store.attachRawData(
                                rawData,
                                fileName: "Photo-\(Int(Date().timeIntervalSince1970)).jpg",
                                mimeType: "image/jpeg",
                                taskId: draft.id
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
            ) { result in
                if case .success(let urls) = result {
                    store.attachDroppedURLs(urls, taskId: draft.id)
                }
            }
        }
    }

    private func applyWhenStateChange(_ newState: ScheduleState) {
        let todayMs = DateEpochConverter.startOfDayMillis(for: Date())
        let targetWhen: Int64?
        switch newState {
        case .today, .thisEvening:
            targetWhen = todayMs
        case .upcoming:
            let fallback = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
            pickedWhenDate = hasWhenDatePicker ? pickedWhenDate : fallback
            hasWhenDatePicker = true
            targetWhen = DateEpochConverter.startOfDayMillis(for: pickedWhenDate)
        case .inbox, .anytime, .someday:
            targetWhen = nil
        }

        let currentDeadline = hasDeadlineDate ? DateEpochConverter.startOfDayMillis(for: pickedDeadlineDate) : nil
        let resolved = WhenScheduleResolver.resolve(
            previousScheduleState: draft.scheduleState,
            previousWhenMillis: draft.whenDate,
            previousDeadlineMillis: currentDeadline,
            newScheduleState: newState,
            newWhenMillis: targetWhen,
            mode: WhenEndDateMode.normalized(store.preferences.whenEndDateMode)
        )
        draft.scheduleState = newState
        draft.whenDate = resolved.whenMillis
        draft.deadline = resolved.deadlineMillis
        if let updatedDl = resolved.deadlineMillis {
            hasDeadlineDate = true
            pickedDeadlineDate = DateEpochConverter.date(fromMillis: updatedDl)
        }
    }

    private func appendChecklistItem() {
        let clean = newChecklistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        _ = store.addChecklistItem(taskId: draft.id, title: clean)
        newChecklistTitle = ""
    }

    private func runMagicBreakdown() {
        isMagicBreakdownBusy = true
        let titleSnap = draft.title
        let notesSnap = draft.notes
        let lang = store.preferences.language
        let taskId = draft.id
        Task {
            let generated = (try? await ThingsbookGeminiService.generateMagicChecklist(
                taskTitle: titleSnap,
                taskNotes: notesSnap,
                lang: lang
            )) ?? []
            await MainActor.run {
                for step in generated {
                    _ = store.addChecklistItem(taskId: taskId, title: step)
                }
                isMagicBreakdownBusy = false
            }
        }
    }

    private func commitSave() {
        if draft.scheduleState == .upcoming {
            draft.whenDate = DateEpochConverter.startOfDayMillis(for: pickedWhenDate)
        } else if draft.scheduleState == .today || draft.scheduleState == .thisEvening {
            draft.whenDate = DateEpochConverter.startOfDayMillis(for: Date())
        } else {
            draft.whenDate = nil
        }

        draft.deadline = hasDeadlineDate ? DateEpochConverter.startOfDayMillis(for: pickedDeadlineDate) : nil
        draft.reminderTime = hasReminder ? Int64(pickedReminderDate.timeIntervalSince1970 * 1000.0) : nil

        if hasTimeblock {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: pickedTimeblockDate)
            draft.scheduledStartMinutes = (comps.hour ?? 9) * 60 + (comps.minute ?? 0)
            if (draft.durationMinutes ?? 0) <= 0 {
                draft.durationMinutes = 30
            }
        } else {
            draft.scheduledStartMinutes = nil
        }

        store.updateTask(draft, tagIds: Array(selectedTagIds))
    }
}
