import SwiftUI
import ThingsbookCore

struct IOSTaskRowView: View {
    @ObservedObject var store: ThingsbookStore
    let task: TaskItem
    var showProjectSubtitle: Bool = true
    var showWhenBadge: Bool = false
    var isSelectedInInspector: Bool = false
    let onTap: () -> Void

    @State private var showQuickScheduleDialog = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            checkboxButton
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if task.isPinned && task.status == .open {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(IOSPalette.todayStar)
                    }
                    if task.isMilestone {
                        Text("◆")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(IOSPalette.milestoneViolet)
                    }

                    Text(task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? store.tr("macos_untitled_todo")
                         : task.title)
                        .font(.system(size: 16, weight: task.isMilestone ? .semibold : .regular))
                        .strikethrough(task.status != .open, color: .secondary)
                        .foregroundStyle(task.status == .open ? .primary : .secondary)
                        .lineLimit(3)
                }

                if showProjectSubtitle, let contextLine = projectOrAreaSubtitle {
                    Text(contextLine)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                metadataPillsRow
            }

            Spacer(minLength: 4)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .hoverEffect(.highlight)
        .thingsTaskDraggable(store: store, task: task)
        .listRowBackground(
            isSelectedInInspector
                ? IOSPalette.accentBlue.opacity(0.12)
                : nil
        )
        .onTapGesture {
            onTap()
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                IOSHaptics.taskCompleted()
                store.toggleTaskCompletion(task)
            } label: {
                Label(
                    task.status == .open ? store.tr("action_complete") : store.tr("action_reopen_todo"),
                    systemImage: task.status == .open ? "checkmark.circle.fill" : "arrow.uturn.backward.circle"
                )
            }
            .tint(IOSPalette.logbookGreen)

            if task.status == .open {
                Button {
                    IOSHaptics.lightTap()
                    store.toggleTaskInProgress(task)
                } label: {
                    Label(
                        task.isInProgress ? store.tr("v33_clear_in_progress") : store.tr("v33_mark_in_progress"),
                        systemImage: "circle.lefthalf.filled"
                    )
                }
                .tint(IOSPalette.todayStar)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                IOSHaptics.mediumTap()
                store.deleteTask(task)
            } label: {
                Label(store.tr("action_delete"), systemImage: "trash")
            }

            if task.status == .open {
                Button {
                    IOSHaptics.lightTap()
                    showQuickScheduleDialog = true
                } label: {
                    Label(store.tr("action_when"), systemImage: "calendar")
                }
                .tint(IOSPalette.todayStar)
            }
        }
        .confirmationDialog(store.tr("action_when"), isPresented: $showQuickScheduleDialog, titleVisibility: .visible) {
            Button(store.tr("view_today")) {
                store.scheduleTasks([task.id], to: .today)
            }
            Button(store.tr("view_this_evening")) {
                store.scheduleTasks([task.id], to: .thisEvening)
            }
            Button(store.tr("date_tomorrow")) {
                var copy = task
                let tmr = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                let tmrMs = DateEpochConverter.startOfDayMillis(for: tmr)
                copy.deadline = WhenScheduleResolver.reconcileDeadlineOnWhenChange(
                    oldWhenMillis: copy.whenDate,
                    oldDeadlineMillis: copy.deadline,
                    newWhenMillis: tmrMs,
                    mode: WhenEndDateMode.normalized(store.preferences.whenEndDateMode)
                )
                copy.scheduleState = .upcoming
                copy.whenDate = tmrMs
                store.updateTask(copy)
            }
            Button(store.tr("view_anytime")) {
                store.scheduleTasks([task.id], to: .anytime)
            }
            Button(store.tr("view_someday")) {
                store.scheduleTasks([task.id], to: .someday)
            }
            Button(store.tr("action_cancel"), role: .cancel) {}
        }
        .contextMenu {
            taskContextMenu
        }
    }

    private var checkboxButton: some View {
        Button {
            IOSHaptics.taskCompleted()
            store.toggleTaskCompletion(task)
        } label: {
            ZStack {
                switch task.status {
                case .completed:
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(IOSPalette.accentBlue)
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                case .canceled:
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.28))
                        .frame(width: 22, height: 22)
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                case .open:
                    if task.isInProgress {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(IOSPalette.todayStar, lineWidth: 2)
                                .frame(width: 22, height: 22)
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(IOSPalette.todayStar)
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1.8)
                            .frame(width: 22, height: 22)
                    }
                }
            }
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var projectOrAreaSubtitle: String? {
        if let pid = task.projectId, let proj = store.project(byId: pid) {
            return proj.title
        }
        if let aid = task.areaId, let area = store.area(byId: aid) {
            return area.title
        }
        return nil
    }

    @ViewBuilder
    private var metadataPillsRow: some View {
        let hasNotes = !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let totalCheck = task.checklistItems.count
        let doneCheck = task.checklistItems.filter(\.isCompleted).count
        let activeAtts = task.attachments.filter { !$0.isDeleted }
        let tbPill = task.formattedTimeblockPill
        let blockedBadge = store.blockedByBadgeText(for: task)

        if hasNotes || totalCheck > 0 || !activeAtts.isEmpty || task.deadline != nil || showWhenBadge || tbPill != nil || !task.tags.isEmpty || blockedBadge != nil || task.recurrenceRule != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if showWhenBadge, let whenLabel = formattedWhenLabel {
                        badgePill(icon: whenIcon, text: whenLabel, tint: IOSPalette.todayStar)
                    }

                    if let tbPill {
                        badgePill(icon: "clock", text: tbPill, tint: IOSPalette.accentBlue)
                    }

                    if let dl = task.deadline {
                        let dlDate = DateEpochConverter.date(fromMillis: dl)
                        let isOverdue = DateEpochConverter.epochDay(for: dlDate) < DateEpochConverter.epochDay(for: Date()) && task.status == .open
                        badgePill(
                            icon: "flag.fill",
                            text: Self.shortDateString(dlDate, locale: store.preferences.language.locale),
                            tint: isOverdue ? IOSPalette.deadlineRed : .secondary
                        )
                    }

                    if totalCheck > 0 {
                        badgePill(icon: "checklist", text: "\(doneCheck)/\(totalCheck)", tint: .secondary)
                    }

                    if !activeAtts.isEmpty {
                        badgePill(icon: "paperclip", text: "\(activeAtts.count)", tint: .secondary)
                    }

                    if hasNotes {
                        Image(systemName: "note.text")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if let rule = task.recurrenceRule {
                        badgePill(
                            icon: "repeat",
                            text: rule.formatShortLabel(locale: store.preferences.language.locale),
                            tint: .secondary
                        )
                    }

                    if let blockedBadge {
                        badgePill(icon: "hourglass", text: blockedBadge, tint: .orange)
                    }

                    ForEach(task.tags.prefix(3)) { tag in
                        Text("#\(tag.title)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    }
                }
            }
        }
    }

    private var whenIcon: String {
        switch task.scheduleState {
        case .today: return "sun.max.fill"
        case .thisEvening: return "moon.stars.fill"
        case .upcoming: return "calendar"
        case .someday: return "cloud.fill"
        default: return "tray"
        }
    }

    private var formattedWhenLabel: String? {
        switch task.scheduleState {
        case .today:
            return store.tr("view_today")
        case .thisEvening:
            return store.tr("view_this_evening")
        case .someday:
            return store.tr("view_someday")
        case .upcoming:
            if let wm = task.whenDate {
                return Self.shortDateString(DateEpochConverter.date(fromMillis: wm), locale: store.preferences.language.locale)
            }
            return store.tr("view_upcoming")
        default:
            return nil
        }
    }

    private func badgePill(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.12)))
    }

    @ViewBuilder
    private var taskContextMenu: some View {
        Button {
            onTap()
        } label: {
            Label(store.tr("action_more_options"), systemImage: "slider.horizontal.3")
        }

        if task.status == .open {
            Menu {
                Button {
                    store.scheduleTasks([task.id], to: .today)
                } label: {
                    Label(store.tr("view_today"), systemImage: "sun.max.fill")
                }
                Button {
                    store.scheduleTasks([task.id], to: .thisEvening)
                } label: {
                    Label(store.tr("view_this_evening"), systemImage: "moon.stars.fill")
                }
                Button {
                    store.scheduleTasks([task.id], to: .anytime)
                } label: {
                    Label(store.tr("view_anytime"), systemImage: "safari.fill")
                }
                Button {
                    store.scheduleTasks([task.id], to: .someday)
                } label: {
                    Label(store.tr("view_someday"), systemImage: "cloud.fill")
                }
            } label: {
                Label(store.tr("action_when"), systemImage: "calendar")
            }

            Button {
                store.toggleTaskInProgress(task)
            } label: {
                Label(
                    task.isInProgress ? store.tr("v33_clear_in_progress") : store.tr("v33_mark_in_progress"),
                    systemImage: "circle.lefthalf.filled"
                )
            }

            Button {
                store.setTasksPinned([task.id], isPinned: !task.isPinned)
            } label: {
                Label(task.isPinned ? store.tr("v25_unpin_task") : store.tr("v25_pin_task"), systemImage: task.isPinned ? "pin.slash" : "pin")
            }

            Button {
                store.startFocusTimer(for: task)
            } label: {
                Label(store.tr("action_focus_timer"), systemImage: "timer")
            }
        }

        Button {
            if (try? store.database.duplicateTask(task.id, copySuffix: store.tr("v25_copy_suffix"))) != nil {
                store.reloadSnapshot()
                store.triggerImmediateCloudSync()
            }
        } label: {
            Label(store.tr("action_duplicate_todo"), systemImage: "doc.on.doc")
        }

        Button {
            store.copyTaskToPasteboard(task)
        } label: {
            Label(store.tr("action_copy_todo"), systemImage: "doc.on.clipboard")
        }

        if task.status == .open {
            Button {
                store.cancelTask(task)
            } label: {
                Label(store.tr("action_cancel_todo"), systemImage: "xmark.circle")
            }
        }

        Divider()

        Button(role: .destructive) {
            store.deleteTask(task)
        } label: {
            Label(store.tr("action_delete"), systemImage: "trash")
        }
    }

    private static func shortDateString(_ date: Date, locale: Locale) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return df.string(from: date)
    }
}
