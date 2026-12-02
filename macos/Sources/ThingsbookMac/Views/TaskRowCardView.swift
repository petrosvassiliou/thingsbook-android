import SwiftUI
import AppKit
import ThingsbookCore

public struct TaskRowCardView: View {
    @ObservedObject var store: ThingsbookStore
    public let task: TaskItem
    public var showContextSubtitle: Bool = true

    @State private var isCollapsedTimeblockPopoverOpen = false
    @State private var isCollapsedDependenciesPopoverOpen = false
    @State private var isCollapsedDeadlinePopoverOpen = false
    @State private var isCollapsedRepeatPopoverOpen = false
    @State private var isCollapsedReminderPopoverOpen = false
    @State private var isCollapsedCustomDurationPopoverOpen = false
    @State private var isInlineQuickEditing = false
    @State private var inlineDraftTitle = ""
    @FocusState private var isInlineTitleFocused: Bool
    @State private var isRowWhenPopoverOpen = false
    @State private var isRowDeadlinePopoverOpen = false
    @State private var isRowMovePopoverOpen = false
    @State private var isHoveringRow = false
    @State private var isHoveringQuickEditIcon = false
    @State private var isHoveringQuickWhenIcon = false
    @State private var isHoveringOpenIcon = false
    @State private var trackpadSwipeOffset: CGFloat = 0

    private var isSelected: Bool {
        store.selectedTaskIds.contains(task.id)
    }

    private var latestTask: TaskItem {
        store.taskIncludingTrash(byId: task.id) ?? task
    }

    private var isInlineExpanded: Bool {
        store.expandedTaskId == task.id && store.usesInlineTaskExpansionForExpandedTask
    }

    private var isTrackpadSwipeEnabled: Bool {
        !isInlineExpanded
            && !isInlineQuickEditing
            && isHoveringRow
            && store.expandedTaskId == nil
            && store.activeSheet == nil
            && !isRowWhenPopoverOpen
            && !isRowDeadlinePopoverOpen
            && !isRowMovePopoverOpen
    }

    public init(store: ThingsbookStore, task: TaskItem, showContextSubtitle: Bool = true) {
        self.store = store
        self.task = task
        self.showContextSubtitle = showContextSubtitle
    }

    public var body: some View {
        Group {
            if isInlineExpanded {
                TaskBentoModalView(
                    store: store,
                    task: latestTask,
                    isInlineCard: true
                )
                .padding(.vertical, 6)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                swipingCollapsedRow
                    .contextMenu {
                        taskContextMenu
                    }
            }
        }
        .onChange(of: isInlineTitleFocused) { wasFocused, nowFocused in
            if wasFocused && !nowFocused && isInlineQuickEditing {
                commitInlineQuickEdit()
            }
        }
        .background(Color.clear.id("scroll-task-\(task.id)"))
    }

    private var swipingCollapsedRow: some View {
        ZStack {
            if abs(trackpadSwipeOffset) > 0.5 {
                trackpadSwipeRevealBackdrop
            }

            collapsedRow
                .offset(x: trackpadSwipeOffset)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(
            MacTrackpadRowSwipeCatcher(
                isEnabled: isTrackpadSwipeEnabled,
                swipeThreshold: 58,
                onOffsetChanged: { nextOffset in
                    if nextOffset == 0 {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            trackpadSwipeOffset = 0
                        }
                    } else {
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            trackpadSwipeOffset = nextOffset
                        }
                    }
                },
                onSwipeRightTriggered: {
                    performTrackpadSwipeRightAction()
                },
                onSwipeLeftTriggered: {
                    store.toggleTaskCompletion(latestTask)
                }
            )
        )
    }

    @ViewBuilder
    private var trackpadSwipeRevealBackdrop: some View {
        let isRightSwipe = trackpadSwipeOffset > 0
        let isArmed = abs(trackpadSwipeOffset) >= 58
        let current = latestTask
        let isTodayInProgressSwipe = store.selectedDestination == .smartView(.today) && current.status == .open

        let spec: (icon: String, label: String, tint: Color) = {
            if isRightSwipe {
                if isTodayInProgressSwipe {
                    return (
                        "circle.lefthalf.filled",
                        current.isInProgress ? store.tr("v33_clear_in_progress") : store.tr("v33_in_progress_badge"),
                        ThingsMacPalette.somedayAmber
                    )
                }
                return (
                    "sun.max.fill",
                    store.tr("view_today"),
                    ThingsMacPalette.todayYellow
                )
            } else {
                if current.status == .open {
                    return (
                        "checkmark.circle.fill",
                        store.tr("action_complete"),
                        ThingsMacPalette.areaGreen
                    )
                }
                return (
                    "arrow.uturn.backward.circle.fill",
                    store.tr("action_reopen_todo"),
                    ThingsMacPalette.accentBlue
                )
            }
        }()

        HStack(spacing: 0) {
            if !isRightSwipe {
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                Image(systemName: spec.icon)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12, weight: .bold))
                Text(spec.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isArmed ? Color.white : spec.tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(isArmed ? spec.tint : spec.tint.opacity(0.16))
            )
            .scaleEffect(isArmed ? 1.03 : 0.96)
            .padding(.horizontal, 10)

            if isRightSwipe {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(spec.tint.opacity(isArmed ? 0.14 : 0.07))
        )
        .allowsHitTesting(false)
    }

    private func performTrackpadSwipeRightAction() {
        let current = latestTask
        if store.selectedDestination == .smartView(.today) && current.status == .open {
            store.toggleTaskInProgress(current)
        } else {
            if current.status != .open {
                store.toggleTaskCompletion(current)
            }
            store.scheduleTasks([current.id], to: .today)
        }
    }

    // MARK: - Always-Collapsed Calm Things-for-Mac Row (Zero Title Truncation)

    private var hasTodayRolloverBadge: Bool {
        guard store.selectedDestination == .smartView(.today),
              task.status == .open,
              task.scheduleState == .today,
              let w = task.whenDate else {
            return false
        }
        let todayEpochDay = DateEpochConverter.epochDay(for: Date())
        return DateEpochConverter.epochDay(forMillis: w) < todayEpochDay
    }

    private var hasAnyCollapsedMetadataBadges: Bool {
        (task.status == .open && task.isInProgress)
            || task.isMilestone
            || store.blockedByBadgeText(for: task) != nil
            || task.resolvedEffort != nil
            || !task.attachments.isEmpty
            || (task.scheduledStartMinutes != nil && task.formattedTimeblockPill != nil)
            || store.formattedActualTimeBadge(for: task) != nil
            || task.formattedStandaloneDurationPill != nil
            || task.reminderTime != nil
            || !task.checklistItems.isEmpty
            || task.recurrenceRule != nil
            || !task.tags.isEmpty
            || hasTodayRolloverBadge
            || task.deadline != nil
    }

    private var rowCheckboxButton: some View {
        ThingsCheckboxButton(
            status: task.status,
            isSomeday: task.scheduleState == .someday,
            isMilestone: task.isMilestone,
            isInProgress: task.isInProgress,
            helpText: store.tr("macos_checkbox_help"),
            onToggleComplete: {
                if isInlineQuickEditing {
                    commitInlineQuickEdit()
                }
                store.toggleTaskCompletion(latestTask)
            },
            onCancelTask: {
                if isInlineQuickEditing {
                    commitInlineQuickEdit()
                }
                store.cancelTask(latestTask)
            },
            onToggleInProgress: {
                if isInlineQuickEditing {
                    commitInlineQuickEdit()
                }
                store.toggleTaskInProgress(latestTask)
            }
        )
    }

    private func titleAndSubtitleBlock(singleLineFixed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if task.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ThingsMacPalette.todayYellow)
                        .thingsTooltip(store.tr("v25_pinned_badge"))
                }

                if task.scheduleState == .thisEvening && store.selectedDestination != .smartView(.today) {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(ThingsMacPalette.eveningPurple)
                }

                Text(task.title.isEmpty ? store.tr("macos_untitled_todo") : task.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(
                        task.status == .open
                            ? (task.title.isEmpty ? Color.secondary : Color.primary)
                            : Color.secondary
                    )
                    .strikethrough(task.status == .canceled, color: .secondary)
                    .lineLimit(singleLineFixed ? 1 : nil)
                    .fixedSize(horizontal: singleLineFixed, vertical: true)

                if !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !showNotesPreviewInCollapsed {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            if showContextSubtitle, let subtitle = contextBreadcrumb {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(singleLineFixed ? 1 : 2)
                    .fixedSize(horizontal: singleLineFixed, vertical: true)
            } else if showNotesPreviewInCollapsed {
                Text(task.notes.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var rowHoverActionsOverlay: some View {
        let showHoverActions = !isInlineQuickEditing && abs(trackpadSwipeOffset) < 2 && (isHoveringRow || isRowWhenPopoverOpen)
        HStack(spacing: 3) {
            rowHoverActionButton(
                systemImage: "pencil",
                isHovered: isHoveringQuickEditIcon,
                tooltip: store.tr("v30_quick_edit_action"),
                onHoverChange: { isHoveringQuickEditIcon = $0 }
            ) {
                beginInlineQuickEdit()
            }

            rowHoverActionButton(
                systemImage: "calendar",
                isHovered: isHoveringQuickWhenIcon || isRowWhenPopoverOpen,
                tooltip: store.tr("action_when"),
                onHoverChange: { isHoveringQuickWhenIcon = $0 }
            ) {
                isRowWhenPopoverOpen = true
            }

            rowHoverActionButton(
                systemImage: "slider.horizontal.3",
                isHovered: isHoveringOpenIcon,
                tooltip: store.tr("v30_open_details_action"),
                onHoverChange: { isHoveringOpenIcon = $0 }
            ) {
                store.openTaskModal(task.id)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ThingsMacPalette.cardSurface.opacity(0.96))
                .shadow(color: Color.black.opacity(0.08), radius: 4, x: 0, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
        )
        .padding(.trailing, 8)
        .padding(.top, 5)
        .opacity(showHoverActions ? 1.0 : 0.0)
        .allowsHitTesting(showHoverActions)
    }

    @ViewBuilder
    private var collapsedMetadataBadgesContent: some View {
        if task.status == .open && task.isInProgress {
            Button {
                store.toggleTaskInProgress(latestTask)
            } label: {
                ThingsInProgressBadgeContent(
                    text: store.tr("v33_in_progress_badge"),
                    fontSize: 11,
                    iconSize: 10
                )
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(ThingsMacPalette.somedayAmber)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(ThingsMacPalette.somedayAmber.opacity(0.14))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(ThingsMacPalette.somedayAmber.opacity(0.30), lineWidth: 0.75)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .thingsTooltip(store.tr("v33_clear_in_progress"))
        }
        if task.isMilestone {
            ThingsMilestoneBadgeContent(
                text: store.tr("v30_milestone_label"),
                fontSize: 11,
                iconSize: 9
            )
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(ThingsMacPalette.milestoneViolet)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 2.5)
            .background(
                Capsule(style: .continuous)
                    .fill(ThingsMacPalette.milestoneViolet.opacity(0.13))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(ThingsMacPalette.milestoneViolet.opacity(0.28), lineWidth: 0.75)
            )
            .thingsTooltip(store.tr("v30_milestone_label"))
        }
        if let blockedBadge = store.blockedByBadgeText(for: task) {
            Button {
                isCollapsedDependenciesPopoverOpen = true
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "hourglass")
                        .font(.system(size: 10, weight: .semibold))
                    Text(blockedBadge)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 230, alignment: .leading)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(ThingsMacPalette.somedayAmber)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(ThingsMacPalette.somedayAmber.opacity(0.14)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .thingsTooltip(blockedBadge)
        }

        if let effort = task.resolvedEffort {
            let tint = effortTint(for: effort)
            let label = effortLocalizedTitle(for: effort)
            Menu {
                effortMenuItems(for: latestTask)
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: effort.sfSymbol)
                        .font(.system(size: 10, weight: .semibold))
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(tint)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(tint.opacity(0.12)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .thingsTooltip("\(store.tr("v30_effort_label")): \(label)")
        }

        if !task.attachments.isEmpty {
            HStack(spacing: 3) {
                Image(systemName: "paperclip")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(task.attachments.count)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.primary.opacity(0.055)))
            .thingsTooltip("\(store.tr("attachments_section_title")): \(task.attachments.count)")
        }

        if task.scheduledStartMinutes != nil, let tbPill = task.formattedTimeblockPill {
            Button {
                isCollapsedTimeblockPopoverOpen = true
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "clock.badge.checkmark")
                        .font(.system(size: 10, weight: .semibold))
                    Text(tbPill)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(ThingsMacPalette.anytimeTeal)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(ThingsMacPalette.anytimeTeal.opacity(0.12)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .thingsTooltip("\(store.tr("macos_tooltip_timeblock")) — \(tbPill)")

            if let actualBadge = store.formattedActualTimeBadge(for: task) {
                Menu {
                    Button(store.tr("v32_reset_actual_time"), role: .destructive) {
                        store.setTaskActualMinutes(latestTask.id, actualMinutes: nil)
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10, weight: .semibold))
                        Text(actualBadge)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(ThingsMacPalette.logbookGreen)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(ThingsMacPalette.logbookGreen.opacity(0.13)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .thingsTooltip(actualBadge)
            }
        } else if let actualBadge = store.formattedActualTimeBadge(for: task) {
            Menu {
                durationMenuItems(for: latestTask)
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                    Text(actualBadge)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(ThingsMacPalette.logbookGreen)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(ThingsMacPalette.logbookGreen.opacity(0.13)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .thingsTooltip(actualBadge)
        } else if let durPill = task.formattedStandaloneDurationPill {
            Menu {
                durationMenuItems(for: latestTask)
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "timer")
                        .font(.system(size: 10, weight: .semibold))
                    Text(durPill)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(ThingsMacPalette.anytimeTeal)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(ThingsMacPalette.anytimeTeal.opacity(0.12)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .thingsTooltip("\(store.tr("v30_duration_label")): \(durPill)")
        }

        if let rem = task.reminderTime {
            Button {
                isCollapsedReminderPopoverOpen = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "bell")
                        .font(.system(size: 10, weight: .semibold))
                    Text(shortTimeString(rem))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(ThingsMacPalette.accentBlue)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(ThingsMacPalette.accentBlue.opacity(0.11)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .thingsTooltip(store.trf("when_task_reminder_set", shortTimeString(rem)))
        }

        if !task.checklistItems.isEmpty {
            let done = task.checklistItems.filter(\.isCompleted).count
            HStack(spacing: 3.5) {
                Image(systemName: "checklist")
                    .font(.system(size: 10))
                Text("\(done)/\(task.checklistItems.count)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.primary.opacity(0.055)))
            .thingsTooltip("\(store.tr("placeholder_checklist")): \(done)/\(task.checklistItems.count)")
        }

        if let rule = task.recurrenceRule {
            Button {
                isCollapsedRepeatPopoverOpen = true
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "repeat")
                        .font(.system(size: 10))
                    Text(rule.formatShortLabel(locale: store.preferences.language.locale))
                        .font(.system(size: 11, weight: .medium))
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.primary.opacity(0.055)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .thingsTooltip("\(store.tr("action_repeat")): \(rule.formatShortLabel(locale: store.preferences.language.locale))")
        }

        ForEach(task.tags.prefix(3)) { tag in
            TagPillBadge(
                title: tag.title,
                isSelected: store.selectedFilterTagId == tag.id,
                showIcon: true
            ) {
                store.selectedFilterTagId = (store.selectedFilterTagId == tag.id) ? nil : tag.id
            }
        }

        if store.selectedDestination == .smartView(.today),
           task.status == .open,
           task.scheduleState == .today,
           let w = task.whenDate {
            let todayEpochDay = DateEpochConverter.epochDay(for: Date())
            let whenEpochDay = DateEpochConverter.epochDay(forMillis: w)
            if whenEpochDay < todayEpochDay {
                let rolloverDays = max(1, todayEpochDay - whenEpochDay)
                Button {
                    if isInlineQuickEditing {
                        commitInlineQuickEdit()
                    }
                    store.scheduleTasks([task.id], to: .upcoming)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("\(rolloverDays)d")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(ThingsMacPalette.somedayAmber)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(ThingsMacPalette.somedayAmber.opacity(0.13))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .thingsTooltip("\(store.tr("date_tomorrow")) (↺ \(rolloverDays)d)")
            }
        }

        if let dl = task.deadline {
            deadlineChip(dl)
        }
    }

    private var collapsedRow: some View {
        let isActivelyBlocked = store.isTaskActivelyBlocked(task)

        return Group {
            if isInlineQuickEditing {
                HStack(alignment: .center, spacing: 12) {
                    rowCheckboxButton

                    HStack(spacing: 6) {
                        if task.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ThingsMacPalette.todayYellow)
                                .thingsTooltip(store.tr("v25_pinned_badge"))
                        }

                        if task.scheduleState == .thisEvening && store.selectedDestination != .smartView(.today) {
                            Image(systemName: "moon.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(ThingsMacPalette.eveningPurple)
                        }

                        TextField(store.tr("placeholder_todo_title"), text: $inlineDraftTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .focused($isInlineTitleFocused)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(ThingsMacPalette.cardSurface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(ThingsMacPalette.accentBlue.opacity(0.55), lineWidth: 1)
                                    )
                            )
                            .onSubmit {
                                commitInlineQuickEdit()
                            }
                            .onExitCommand {
                                cancelInlineQuickEdit()
                            }

                        Button {
                            commitInlineQuickEdit()
                        } label: {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(ThingsMacPalette.accentBlue)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .thingsTooltip(store.tr("action_done"))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            } else if !hasAnyCollapsedMetadataBadges {
                HStack(alignment: .top, spacing: 12) {
                    rowCheckboxButton
                        .padding(.top, 1.5)
                    titleAndSubtitleBlock(singleLineFixed: false)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // Only use the single-line layout when 100% of the task title + subtitle AND all badges fit without truncating a single character;
                // otherwise give the task title the full width (wrapping cleanly across lines) and flow metadata pills underneath.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 12) {
                        rowCheckboxButton
                        titleAndSubtitleBlock(singleLineFixed: true)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 10)
                        HStack(spacing: 6) {
                            collapsedMetadataBadgesContent
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 12) {
                            rowCheckboxButton
                                .padding(.top, 1.5)
                            titleAndSubtitleBlock(singleLineFixed: false)
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }

                        ThingsFlowLayout(horizontalSpacing: 6, verticalSpacing: 5) {
                            collapsedMetadataBadgesContent
                        }
                        .padding(.leading, 30)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .opacity(isActivelyBlocked ? 0.62 : 1.0)
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .overlay(alignment: .topTrailing) {
            rowHoverActionsOverlay
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isSelected
                        ? ThingsMacPalette.accentBlue.opacity(0.13)
                        : (isHoveringRow ? Color.primary.opacity(0.04) : Color.clear)
                )
        )
        .background(alignment: .trailing) {
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isCollapsedDependenciesPopoverOpen) {
                        DependenciesPopoverView(store: store, task: latestTask)
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isCollapsedCustomDurationPopoverOpen) {
                        CustomDurationPopoverView(
                            store: store,
                            currentDurationMinutes: latestTask.durationMinutes
                        ) { customMins in
                            store.setTaskStandaloneDuration(latestTask.id, durationMinutes: customMins)
                        }
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isCollapsedTimeblockPopoverOpen) {
                        TimeblockPopoverView(
                            store: store,
                            currentStartMinutes: latestTask.scheduledStartMinutes,
                            currentDurationMinutes: latestTask.durationMinutes
                        ) { startMins, durMins in
                            store.setTaskTimeblock(latestTask.id, startMinutes: startMins, durationMinutes: durMins)
                        }
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isCollapsedReminderPopoverOpen) {
                        WhenPopoverView(
                            store: store,
                            currentSchedule: latestTask.scheduleState,
                            currentWhenMillis: latestTask.whenDate,
                            currentReminderMillis: latestTask.reminderTime,
                            onApply: applyRowWhenSelection
                        )
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isCollapsedRepeatPopoverOpen) {
                        RepeatEditorPopoverView(store: store, currentRule: latestTask.recurrenceRule) { newRule in
                            var copy = latestTask
                            copy.recurrenceRule = newRule
                            if newRule != nil && copy.whenDate == nil {
                                copy.scheduleState = .today
                                copy.whenDate = DateEpochConverter.startOfDayMillis(for: Date())
                            }
                            store.updateTask(copy)
                        }
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isCollapsedDeadlinePopoverOpen) {
                        DeadlinePopoverView(store: store, currentDeadlineMillis: latestTask.deadline) { dl in
                            var copy = latestTask
                            copy.deadline = dl
                            store.updateTask(copy)
                        }
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isRowWhenPopoverOpen) {
                        WhenPopoverView(
                            store: store,
                            currentSchedule: latestTask.scheduleState,
                            currentWhenMillis: latestTask.whenDate,
                            currentReminderMillis: latestTask.reminderTime,
                            onApply: applyRowWhenSelection
                        )
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isRowDeadlinePopoverOpen) {
                        DeadlinePopoverView(store: store, currentDeadlineMillis: latestTask.deadline) { dl in
                            var copy = latestTask
                            copy.deadline = dl
                            store.updateTask(copy)
                        }
                    }
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: $isRowMovePopoverOpen) {
                        MoveDestinationPopoverView(store: store, task: latestTask) { projId, headId, areaId, schedOverride in
                            var copy = latestTask
                            copy.projectId = projId
                            copy.headingId = headId
                            copy.areaId = areaId
                            if let schedOverride {
                                copy.scheduleState = schedOverride
                            }
                            store.updateTask(copy)
                        }
                    }
            }
            .padding(.trailing, 24)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringRow = hovering
            if !hovering {
                isHoveringQuickEditIcon = false
                isHoveringQuickWhenIcon = false
                isHoveringOpenIcon = false
            }
        }
        .thingsInstantTaskTap(
            isEnabled: !isInlineQuickEditing,
            onSingleClick: { modifiers in
                store.handleRowClick(taskId: task.id, modifiers: modifiers)
            },
            onDoubleClick: {
                store.openTaskModal(task.id)
            }
        )
    }

    private func rowHoverActionButton(
        systemImage: String,
        isHovered: Bool,
        tooltip: String,
        onHoverChange: @escaping (Bool) -> Void,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHovered ? ThingsMacPalette.accentBlue : .secondary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isHovered
                                ? ThingsMacPalette.accentBlue.opacity(0.13)
                                : Color.primary.opacity(0.055)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover(perform: onHoverChange)
        .thingsTooltip(tooltip)
    }

    private func beginInlineQuickEdit() {
        inlineDraftTitle = latestTask.title
        isInlineQuickEditing = true
        store.selectedTaskIds = [task.id]
        store.lastSelectedTaskId = task.id
        DispatchQueue.main.async {
            isInlineTitleFocused = true
        }
    }

    private func commitInlineQuickEdit() {
        let trimmed = inlineDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        isInlineQuickEditing = false
        isInlineTitleFocused = false
        var copy = latestTask
        let parsed = store.parseSmartSyntax(trimmed)
        if parsed.hasAnyMatch {
            copy.title = parsed.cleanTitle
            if let sched = parsed.scheduleState {
                copy.scheduleState = sched
                copy.whenDate = parsed.whenDate
            }
            if let dl = parsed.deadline {
                copy.deadline = dl
            }
            if let dur = parsed.durationMinutes {
                copy.durationMinutes = dur
            }
            if parsed.isMilestone {
                copy.isMilestone = true
            }
            if parsed.isInProgress && copy.status == .open {
                copy.isInProgress = true
            }
            if let proj = parsed.matchedProject {
                copy.projectId = proj.id
                copy.headingId = nil
                copy.areaId = proj.areaId
                if copy.scheduleState == .inbox && parsed.scheduleState == nil {
                    copy.scheduleState = .anytime
                }
            } else if let area = parsed.matchedArea {
                copy.projectId = nil
                copy.headingId = nil
                copy.areaId = area.id
                if copy.scheduleState == .inbox && parsed.scheduleState == nil {
                    copy.scheduleState = .anytime
                }
            }
            var mergedTagIds = copy.tagIds
            for tid in parsed.matchedTagIds where !mergedTagIds.contains(tid) {
                mergedTagIds.append(tid)
            }
            store.updateTask(copy, tagIds: mergedTagIds)
        } else if copy.title != trimmed {
            copy.title = trimmed
            store.updateTask(copy)
        }
    }

    private func cancelInlineQuickEdit() {
        isInlineQuickEditing = false
        isInlineTitleFocused = false
        inlineDraftTitle = latestTask.title
    }

    private func applyRowWhenSelection(_ resolved: ResolvedWhenSelection) {
        var copy = latestTask
        if isInlineQuickEditing {
            let trimmed = inlineDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                copy.title = trimmed
            }
        }
        copy.scheduleState = resolved.scheduleState
        copy.whenDate = resolved.whenDateEpochMillis
        copy.reminderTime = resolved.reminderEpochMillis
        store.updateTask(copy)
    }

    private var showNotesPreviewInCollapsed: Bool {
        !showContextSubtitle && !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Context Menu & Helpers

    @ViewBuilder
    private var taskContextMenu: some View {
        let isBatchContext = store.selectedTaskIds.count > 1 && store.selectedTaskIds.contains(task.id)

        if isBatchContext {
            Button(store.tr("action_complete")) {
                store.completeSelectedTasks()
            }
            Button(store.tr("view_today")) {
                store.scheduleSelectedTasks(.today)
            }
            Button(store.tr("date_tomorrow")) {
                store.scheduleSelectedTasks(.upcoming)
            }
            Button(store.tr("v25_batch_someday")) {
                store.scheduleSelectedTasks(.someday)
            }
            Button(store.tr("v25_batch_pin")) {
                store.togglePinForSelectedTasks()
            }
            Button {
                store.toggleMilestoneForSelectedTasks()
            } label: {
                Label(store.tr("v30_mark_as_milestone"), systemImage: "diamond")
            }
            let openSelected = store.allOpenTasks.filter { store.selectedTaskIds.contains($0.id) && $0.status == .open }
            if !openSelected.isEmpty {
                let allInProg = openSelected.allSatisfy(\.isInProgress)
                Button {
                    store.toggleInProgressForSelectedTasks()
                } label: {
                    Label(
                        store.tr(allInProg ? "v33_clear_in_progress" : "v33_mark_in_progress"),
                        systemImage: "circle.lefthalf.filled"
                    )
                }
            }
            Button(store.tr("v25_batch_duplicate")) {
                store.duplicateSelectedTasks()
            }
            Divider()
            Button(role: .destructive) {
                store.deleteSelectedTasks()
            } label: {
                Text(store.tr("action_delete"))
            }
        } else {
            Button {
                store.openTaskModal(task.id)
            } label: {
                Label(store.tr("v30_open_details_action"), systemImage: "slider.horizontal.3")
            }
            Button {
                store.toggleTaskCompletion(latestTask)
            } label: {
                Label(
                    task.status == .completed ? store.tr("action_reopen_todo") : store.tr("action_complete"),
                    systemImage: task.status == .completed ? "arrow.uturn.backward.circle" : "checkmark.circle"
                )
            }
            Divider()
            Menu {
                Button {
                    store.scheduleTasks([latestTask.id], to: .today)
                } label: {
                    Label(store.tr("view_today"), systemImage: "sun.max.fill")
                }
                Button {
                    store.scheduleTasks([latestTask.id], to: .thisEvening)
                } label: {
                    Label(store.tr("view_this_evening"), systemImage: "moon.stars.fill")
                }
                Button {
                    store.scheduleTasks([latestTask.id], to: .upcoming)
                } label: {
                    Label(store.tr("date_tomorrow"), systemImage: "sun.horizon.fill")
                }
                Button {
                    store.scheduleTasks([latestTask.id], to: .someday)
                } label: {
                    Label(store.tr("view_someday"), systemImage: "cloud.fill")
                }
                Divider()
                Button {
                    if isInlineQuickEditing {
                        commitInlineQuickEdit()
                    }
                    isRowWhenPopoverOpen = true
                } label: {
                    Label(store.tr("repeat_ends_pick_date"), systemImage: "calendar")
                }
            } label: {
                Label(store.tr("action_when"), systemImage: "calendar")
            }
            Button {
                isRowDeadlinePopoverOpen = true
            } label: {
                Label("\(store.tr("action_deadline"))…", systemImage: "flag")
            }
            Button {
                isRowMovePopoverOpen = true
            } label: {
                Label("\(store.tr("action_move"))…", systemImage: "folder")
            }
            if let pid = latestTask.projectId {
                let projectHeadings = (store.headingsByProject[pid] ?? [])
                    .filter { !$0.isDeleted && !$0.isArchived }
                    .sorted {
                        if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                        return $0.id < $1.id
                    }
                if !projectHeadings.isEmpty {
                    Menu {
                        Button {
                            var copy = latestTask
                            copy.headingId = nil
                            store.updateTask(copy)
                        } label: {
                            if latestTask.headingId == nil {
                                Label(store.tr("v30_board_ungrouped_column"), systemImage: "checkmark")
                            } else {
                                Text(store.tr("v30_board_ungrouped_column"))
                            }
                        }
                        Divider()
                        ForEach(projectHeadings) { heading in
                            Button {
                                var copy = latestTask
                                copy.headingId = heading.id
                                store.updateTask(copy)
                            } label: {
                                if latestTask.headingId == heading.id {
                                    Label(heading.title, systemImage: "checkmark")
                                } else {
                                    Text(heading.title)
                                }
                            }
                        }
                    } label: {
                        Label(store.tr("entity_heading"), systemImage: "flag.checkered")
                    }
                }
            }
            Divider()
            Button {
                store.setTasksPinned([latestTask.id], isPinned: !latestTask.isPinned)
            } label: {
                Label(
                    store.tr(latestTask.isPinned ? "v25_unpin_task" : "v25_pin_task"),
                    systemImage: latestTask.isPinned ? "pin.slash" : "pin"
                )
            }
            Button {
                store.setTasksMilestone([latestTask.id], isMilestone: !latestTask.isMilestone)
            } label: {
                Label(
                    store.tr(latestTask.isMilestone ? "v30_remove_milestone" : "v30_mark_as_milestone"),
                    systemImage: latestTask.isMilestone ? "diamond.fill" : "diamond"
                )
            }
            if latestTask.status == .open {
                Button {
                    store.toggleTaskInProgress(latestTask)
                } label: {
                    Label(
                        store.tr(latestTask.isInProgress ? "v33_clear_in_progress" : "v33_mark_in_progress"),
                        systemImage: "circle.lefthalf.filled"
                    )
                }
            }
            Button {
                store.setTasksPrivate([latestTask.id], isPrivate: !latestTask.isPrivate)
            } label: {
                Label(
                    store.tr(latestTask.isPrivate ? "v37_clear_private" : "v37_mark_private"),
                    systemImage: latestTask.isPrivate ? "lock.open" : "lock.fill"
                )
            }
            Button {
                _ = try? store.database.duplicateTask(task.id, copySuffix: store.tr("v25_copy_suffix"))
            } label: {
                Label(store.tr("action_duplicate_todo"), systemImage: "plus.square.on.square")
            }
            Divider()
            Button {
                store.cancelTask(latestTask)
            } label: {
                Label(
                    task.status == .canceled ? store.tr("action_reopen_todo") : store.tr("action_cancel_todo"),
                    systemImage: task.status == .canceled ? "arrow.uturn.backward.circle" : "xmark.circle"
                )
            }
            Button(role: .destructive) {
                store.deleteTask(latestTask)
            } label: {
                Label(store.tr("action_delete"), systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func durationMenuItems(for targetTask: TaskItem) -> some View {
        ForEach(TaskItem.standaloneDurationPresets, id: \.self) { mins in
            let isCurrent = targetTask.durationMinutes == mins
            Button {
                store.setTaskStandaloneDuration(targetTask.id, durationMinutes: mins)
            } label: {
                if isCurrent {
                    Label(TaskItem.formatCompactDuration(mins), systemImage: "checkmark")
                } else {
                    Text(TaskItem.formatCompactDuration(mins))
                }
            }
        }
        Divider()
        Button(store.tr("v30_duration_custom")) {
            if targetTask.id == task.id {
                isCollapsedCustomDurationPopoverOpen = true
            } else {
                store.openTaskModal(targetTask.id)
            }
        }
        if (targetTask.durationMinutes ?? 0) > 0 {
            Button(store.tr("v30_duration_clear"), role: .destructive) {
                store.setTaskStandaloneDuration(targetTask.id, durationMinutes: nil)
            }
        }
        if (targetTask.actualMinutes ?? 0) > 0 {
            Button(store.tr("v32_reset_actual_time"), role: .destructive) {
                store.setTaskActualMinutes(targetTask.id, actualMinutes: nil)
            }
        }
    }

    @ViewBuilder
    private func effortMenuItems(for targetTask: TaskItem) -> some View {
        ForEach(TaskEffortLevel.allCases, id: \.rawValue) { level in
            let isCurrent = targetTask.resolvedEffort == level
            Button {
                store.setTaskEffort(targetTask.id, effortLevel: level.rawValue)
            } label: {
                Label(
                    effortLocalizedTitle(for: level),
                    systemImage: isCurrent ? "checkmark" : level.sfSymbol
                )
            }
        }
        if targetTask.resolvedEffort != nil {
            Divider()
            Button(store.tr("v30_effort_none")) {
                store.setTaskEffort(targetTask.id, effortLevel: nil)
            }
        }
    }

    private func effortLocalizedTitle(for effort: TaskEffortLevel) -> String {
        switch effort {
        case .quickWin:
            return store.tr("v30_effort_quick_win")
        case .medium:
            return store.tr("v30_effort_medium")
        case .deepFocus:
            return store.tr("v30_effort_deep_focus")
        }
    }

    private func effortTint(for effort: TaskEffortLevel) -> Color {
        switch effort {
        case .quickWin:
            return ThingsMacPalette.anytimeTeal
        case .medium:
            return ThingsMacPalette.accentBlue
        case .deepFocus:
            return ThingsMacPalette.eveningPurple
        }
    }

    private var contextBreadcrumb: String? {
        if let pid = task.projectId, let proj = store.project(byId: pid) {
            if let aid = proj.areaId, let area = store.area(byId: aid) {
                return "\(area.title) › \(proj.title)"
            }
            return proj.title
        }
        if let aid = task.areaId, let area = store.area(byId: aid) {
            return area.title
        }
        return nil
    }

    private func deadlineSummaryInfo(for millis: Int64) -> (label: String, isUrgent: Bool) {
        let todayDay = DateEpochConverter.epochDay(for: Date())
        let dlDay = DateEpochConverter.epochDay(forMillis: millis)
        let diff = dlDay - todayDay
        let isUrgent = diff <= 1
        let label: String = {
            if diff == 0 { return store.tr("deadline_today") }
            if diff < 0 { return store.trf("deadline_days_overdue", abs(diff)) }
            return store.trf("deadline_days_left", diff)
        }()
        return (label, isUrgent)
    }

    private func deadlineChip(_ millis: Int64) -> some View {
        let info = deadlineSummaryInfo(for: millis)
        return Button {
            isCollapsedDeadlinePopoverOpen = true
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: "flag")
                    .font(.system(size: 10, weight: .semibold))
                Text(info.label)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(info.isUrgent ? ThingsMacPalette.deadlineCrimson : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(
                Capsule().fill(info.isUrgent ? ThingsMacPalette.deadlineCrimson.opacity(0.12) : Color.primary.opacity(0.055))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .thingsTooltip("\(store.tr("action_deadline")): \(info.label)")
    }

    private func shortTimeString(_ millis: Int64) -> String {
        let df = DateFormatter()
        df.timeStyle = .short
        return df.string(from: DateEpochConverter.date(fromMillis: millis))
    }
}

// MARK: - Checklist Row with Up / Down / Delete Controls

struct ChecklistItemRowView: View {
    @ObservedObject var store: ThingsbookStore
    let item: ChecklistItem
    let allItems: [ChecklistItem]
    @State private var text: String = ""
    @State private var saveTask: Task<Void, Never>?

    private var latestParentChecklistItems: [ChecklistItem] {
        (store.allOpenTasks + store.logbookTasks + store.trashedTasks)
            .first(where: { $0.id == item.taskId })?
            .checklistItems ?? allItems
    }

    private var latestItem: ChecklistItem {
        latestParentChecklistItems.first(where: { $0.id == item.id }) ?? item
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                saveTask?.cancel()
                var copy = latestItem
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    copy.title = clean
                }
                copy.isCompleted.toggle()
                try? store.database.updateChecklistItem(copy)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(item.isCompleted ? ThingsMacPalette.accentBlue : .secondary)
            }
            .buttonStyle(.plain)
            .thingsTooltip(item.isCompleted ? store.tr("action_reopen_todo") : store.tr("action_complete"))

            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(item.isCompleted ? .secondary : .primary)
                .strikethrough(item.isCompleted, color: .secondary)
                .onSubmit {
                    saveTask?.cancel()
                    commitTitle()
                }

            Spacer()

            HStack(spacing: 5) {
                Button {
                    saveTask?.cancel()
                    commitTitle()
                    store.moveChecklistItem(latestItem, in: latestParentChecklistItems, direction: -1)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .thingsTooltip(store.tr("subtask_move_up"))

                Button {
                    saveTask?.cancel()
                    commitTitle()
                    store.moveChecklistItem(latestItem, in: latestParentChecklistItems, direction: 1)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .thingsTooltip(store.tr("subtask_move_down"))

                Button {
                    saveTask?.cancel()
                    try? store.database.deleteChecklistItem(id: item.id, taskId: item.taskId)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .thingsTooltip(store.tr("subtask_delete"))
            }
        }
        .padding(.vertical, 2)
        .onAppear { text = latestItem.title }
        .onDisappear {
            saveTask?.cancel()
            commitTitle()
        }
        .onChange(of: item.title) { _, newVal in
            if text != newVal { text = newVal }
        }
        .onChange(of: text) { _, _ in
            saveTask?.cancel()
            saveTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                commitTitle()
            }
        }
    }

    private func commitTitle() {
        let current = latestItem
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != current.title else { return }
        var copy = current
        copy.title = clean
        try? store.database.updateChecklistItem(copy)
    }
}
