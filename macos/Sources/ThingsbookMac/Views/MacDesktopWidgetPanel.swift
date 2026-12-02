import AppKit
import SwiftUI
import ThingsbookCore

private final class ThingsDesktopWidgetNSPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class MacDesktopWidgetController {
    public static let shared = MacDesktopWidgetController()

    private weak var store: ThingsbookStore?
    private var panel: ThingsDesktopWidgetNSPanel?
    private static let frameAutosaveKey = "ThingsbookDesktopWidgetFrameV1"

    private init() {}

    public var isVisible: Bool {
        panel?.isVisible == true
    }

    public func bind(to store: ThingsbookStore) {
        self.store = store
        if store.preferences.desktopWidgetVisible && !store.isLocked {
            showWidget(activateFocus: false)
        }
    }

    public func toggleWidget() {
        guard let store else { return }
        if isVisible {
            hideWidget(persistPreference: true)
        } else {
            var next = store.preferences
            next.desktopWidgetVisible = true
            store.preferences = next
            showWidget(activateFocus: false)
        }
    }

    public func syncPinLevel() {
        guard let panel, let store else { return }
        applyPanelLevel(panel, pinnedOnTop: store.preferences.desktopWidgetPinnedOnTop)
    }

    public func showWidget(activateFocus: Bool) {
        guard let store, !store.isLocked else { return }
        let targetPanel: ThingsDesktopWidgetNSPanel
        if let existing = panel {
            targetPanel = existing
        } else {
            let rect = NSRect(x: 0, y: 0, width: 324, height: 348)
            let created = ThingsDesktopWidgetNSPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel, .resizable],
                backing: .buffered,
                defer: false
            )
            created.isFloatingPanel = true
            created.hidesOnDeactivate = false
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.isMovableByWindowBackground = true
            created.minSize = NSSize(width: 280, height: 240)
            created.maxSize = NSSize(width: 460, height: 620)
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            created.setFrameAutosaveName(Self.frameAutosaveKey)

            let rootView = MacDesktopWidgetContentView(
                store: store,
                onClose: { [weak self] in
                    self?.hideWidget(persistPreference: true)
                },
                onTogglePin: { [weak self] in
                    guard let self, let s = self.store else { return }
                    var prefs = s.preferences
                    prefs.desktopWidgetPinnedOnTop.toggle()
                    s.preferences = prefs
                    self.syncPinLevel()
                }
            )
            let hosting = NSHostingView(rootView: rootView)
            hosting.frame = rect
            hosting.autoresizingMask = [.width, .height]
            created.contentView = hosting

            if !created.setFrameUsingName(Self.frameAutosaveKey), let screen = NSScreen.main {
                let visible = screen.visibleFrame
                let origin = NSPoint(
                    x: visible.maxX - rect.width - 24,
                    y: visible.maxY - rect.height - 24
                )
                created.setFrameOrigin(origin)
            }
            self.panel = created
            targetPanel = created
        }

        applyPanelLevel(targetPanel, pinnedOnTop: store.preferences.desktopWidgetPinnedOnTop)
        targetPanel.orderFrontRegardless()
        if activateFocus {
            targetPanel.makeKey()
        }
    }

    public func hideWidget(persistPreference: Bool) {
        panel?.orderOut(nil)
        if persistPreference, let store, store.preferences.desktopWidgetVisible {
            var prefs = store.preferences
            prefs.desktopWidgetVisible = false
            store.preferences = prefs
        }
    }

    private func applyPanelLevel(_ panel: NSPanel, pinnedOnTop: Bool) {
        if pinnedOnTop {
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
    }
}

private struct MacDesktopWidgetContentView: View {
    @ObservedObject var store: ThingsbookStore
    let onClose: () -> Void
    let onTogglePin: () -> Void

    @State private var selectedMode: String = "today"
    @State private var quickTitle: String = ""

    private var activeProjects: [Project] {
        store.projects.filter { !$0.isDeleted && $0.status == .active }
    }

    private var currentProject: Project? {
        if selectedMode.hasPrefix("proj:") {
            let pid = String(selectedMode.dropFirst(5))
            return activeProjects.first(where: { $0.id == pid }) ?? activeProjects.first
        }
        return nil
    }

    private var displayedTasks: [TaskItem] {
        if let proj = currentProject {
            return store.tasksForProject(proj.id).filter { !$0.isDeleted && $0.status == .open }
        }
        var seen = Set<String>()
        return (store.todayDaytimeTasks + store.thisEveningTasks)
            .filter { !$0.isDeleted && $0.status == .open && seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            if let proj = currentProject {
                projectProgressBanner(proj)
            } else if let cap = store.todayCapacitySummary() {
                HStack(spacing: 5) {
                    Image(systemName: "clock")
                        .font(.system(size: 10, weight: .semibold))
                    Text(cap.pillText)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(ThingsMacPalette.accentBlue)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(ThingsMacPalette.accentBlue.opacity(0.13))
                )
            }

            ScrollView(.vertical, showsIndicators: false) {
                if displayedTasks.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: currentProject == nil ? "sun.max" : "checkmark.circle")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(store.tr(currentProject == nil ? "empty_today" : "empty_view"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(displayedTasks.prefix(12)) { task in
                            widgetTaskRow(task)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().opacity(0.5)

            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ThingsMacPalette.accentBlue)

                TextField(store.tr("macos_untitled_todo"), text: $quickTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit(addQuickWidgetTask)

                if !quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        addQuickWidgetTask()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ThingsMacPalette.accentBlue)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.9)
                )
        )
        .preferredColorScheme(store.resolvedColorScheme)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Menu {
                Button {
                    selectedMode = "today"
                } label: {
                    Label(store.tr("view_today"), systemImage: "sun.max.fill")
                }
                if !activeProjects.isEmpty {
                    Divider()
                    ForEach(activeProjects) { proj in
                        Button {
                            selectedMode = "proj:\(proj.id)"
                        } label: {
                            Label(proj.title, systemImage: "folder")
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: currentProject == nil ? "sun.max.fill" : "folder.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(currentProject == nil ? ThingsMacPalette.todayYellow : ThingsMacPalette.accentBlue)
                    Text(currentProject?.title ?? store.tr("view_today"))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Text("\(displayedTasks.count)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.07)))

            Button(action: onTogglePin) {
                Image(systemName: store.preferences.desktopWidgetPinnedOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(store.preferences.desktopWidgetPinnedOnTop ? ThingsMacPalette.accentBlue : .secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .thingsTooltip(store.tr("macos_desktop_widget_pin"))

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .thingsTooltip(store.tr("macos_desktop_widget_hide"))
        }
    }

    private func projectProgressBanner(_ proj: Project) -> some View {
        HStack(spacing: 7) {
            ProjectProgressRing(
                progress: proj.progress,
                inProgressProgress: proj.inProgressProgress,
                size: 13,
                tint: ThingsMacPalette.accentBlue,
                isCompleted: proj.status == .completed
            )
            Text("\(proj.completedTaskCount)/\(proj.totalTaskCount)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func widgetTaskRow(_ task: TaskItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                store.toggleTaskCompletion(task)
            } label: {
                Image(systemName: task.isInProgress ? "circle.lefthalf.filled" : "square")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(task.isInProgress ? ThingsMacPalette.somedayAmber : .secondary)
                    .padding(.top, 1)
            }
            .buttonStyle(.plain)

            Button {
                NSApplication.shared.activate(ignoringOtherApps: true)
                if let pid = task.projectId {
                    store.selectedDestination = .project(pid)
                } else {
                    store.selectedDestination = .smartView(.today)
                }
                store.selectedTaskIds = [task.id]
            } label: {
                HStack(spacing: 5) {
                    Text(task.title.isEmpty ? store.tr("macos_untitled_todo") : task.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 2)

                    if let dur = task.durationMinutes, dur > 0 {
                        Text(TaskItem.formatHoursMinutes(dur))
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func addQuickWidgetTask() {
        let clean = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        quickTitle = ""
        if let proj = currentProject {
            _ = try? store.database.createTask(
                title: clean,
                scheduleState: .anytime,
                projectId: proj.id,
                areaId: proj.areaId
            )
        } else {
            let todayStart = DateEpochConverter.startOfDayMillis(for: Date())
            _ = try? store.database.createTask(
                title: clean,
                scheduleState: .today,
                whenDate: todayStart
            )
        }
    }
}
