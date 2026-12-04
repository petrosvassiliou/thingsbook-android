import SwiftUI
import ThingsbookCore
import UIKit

struct IOSRootNavigationView: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.openWindow) private var openWindow

    @State private var navPath: [NavigationDestination] = []
    @State private var searchText = ""
    @State private var sheetEditingTask: TaskItem?
    @State private var inspectorSelectedTaskId: String?
    @State private var isQuickCaptureOpen = false
    @State private var quickCaptureTarget: NavigationDestination?
    @State private var collapsedAreaIds: Set<String> = []
    @State private var isManageTagsPresented = false
    @State private var isSidebarDrawerPresented = false

    private var isPadDevice: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        GeometryReader { geo in
            let layout = IOSAdaptivePostureEngine.resolveGeometry(
                windowSize: geo.size,
                isPadIdiom: isPadDevice,
                isSidebarVisible: store.preferences.sidebarVisible,
                isInspectorVisible: store.isInspectorVisible
            )

            Group {
                switch layout.posture {
                case .compactPhone:
                    compactPhoneHubLayout
                case .duoFoldableBook:
                    duoFoldableBookLayout(layout: layout)
                case .duoFoldableTabletop:
                    duoFoldableTabletopLayout(layout: layout, totalHeight: geo.size.height)
                case .iPadSplitTwoColumn, .iPadDesktopThreeColumn:
                    iPadMultiColumnWorkspaceLayout(layout: layout)
                }
            }
        }
        .sheet(item: $sheetEditingTask) { task in
            IOSTaskDetailSheet(store: store, initialTask: task)
        }
        .sheet(isPresented: $isSidebarDrawerPresented) {
            NavigationStack {
                hubSidebarList(isCompactPhone: false, onPickedDestination: { dest in
                    store.selectedDestination = dest
                    isSidebarDrawerPresented = false
                })
                .navigationTitle("Thingsbook")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(store.tr("action_done")) {
                            isSidebarDrawerPresented = false
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $isQuickCaptureOpen) {
            IOSQuickCaptureSheet(
                store: store,
                initialDestination: quickCaptureTarget ?? store.selectedDestination
            )
        }
        .sheet(isPresented: $store.isQuickEntryPresented) {
            IOSQuickCaptureSheet(
                store: store,
                initialDestination: store.selectedDestination,
                prefillTitle: store.quickEntryPrefillTitle,
                prefillNotes: store.quickEntryPrefillNotes,
                autoStartVoice: store.quickEntryAutoStartVoice
            )
        }
        .sheet(isPresented: $store.isSettingsPresented) {
            IOSSettingsSheetView(store: store)
        }
        .sheet(isPresented: $store.isGeminiSheetPresented) {
            IOSGeminiAssistantSheet(store: store)
        }
        .sheet(isPresented: $store.isWeeklyReviewPresented) {
            IOSWeeklyReviewSheet(store: store)
        }
        .sheet(isPresented: $store.isTemplatesSheetPresented) {
            IOSTemplatesSheet(store: store)
        }
        .sheet(isPresented: $store.isNewProjectSheetPresented) {
            IOSProjectEditorSheet(store: store, existingProject: nil, defaultAreaId: store.newProjectDefaultAreaId)
        }
        .sheet(item: $store.editingProject) { proj in
            IOSProjectEditorSheet(store: store, existingProject: proj, defaultAreaId: proj.areaId)
        }
        .sheet(isPresented: $store.isNewAreaSheetPresented) {
            IOSAreaEditorSheet(store: store, existingArea: nil)
        }
        .sheet(item: $store.editingArea) { area in
            IOSAreaEditorSheet(store: store, existingArea: area)
        }
        .sheet(isPresented: $store.isPerspectiveEditorPresented) {
            IOSPerspectiveEditorSheet(store: store, existing: store.editingPerspective)
        }
        .sheet(isPresented: $isManageTagsPresented) {
            IOSTagManagerSheet(store: store)
        }
    }

    // MARK: - 1. Folded iPhone Cover / Slide Over (< 600pt)

    private var compactPhoneHubLayout: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationStack(path: $navPath) {
                hubSidebarList(isCompactPhone: true, onPickedDestination: nil)
                    .navigationTitle("Thingsbook")
                    .searchable(text: $searchText, prompt: store.tr("quick_find_placeholder"))
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            syncStatusToolbarButton
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            workspaceOverflowMenu(includeSidebarToggle: false, includeInspectorToggle: false)
                        }
                    }
                    .navigationDestination(for: NavigationDestination.self) { destination in
                        destinationDetailView(
                            for: destination,
                            openTasksInlineInInspector: false
                        )
                        .onAppear {
                            store.selectedDestination = destination
                        }
                    }
            }

            magicPlusFloatingButton(currentDestination: navPath.last)
                .padding(.trailing, 20)
                .padding(.bottom, navPath.isEmpty ? 74 : 22)
        }
    }

    // MARK: - 2. Unfolded iPhone Duo Book Posture (Crease-Aligned 50/50 Dual-Leaf)

    private func duoFoldableBookLayout(layout: IOSResolvedWorkspaceGeometry) -> some View {
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 0) {
                if layout.showPersistentSidebar {
                    NavigationStack {
                        hubSidebarList(isCompactPhone: false, onPickedDestination: { dest in
                            store.selectedDestination = dest
                        })
                        .navigationTitle("Thingsbook")
                        .searchable(text: $searchText, prompt: store.tr("quick_find_placeholder"))
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) { syncStatusToolbarButton }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    store.toggleInspector()
                                } label: {
                                    Image(systemName: "sidebar.trailing")
                                }
                            }
                        }
                    }
                    .frame(width: layout.sidebarWidth)

                    duoCreaseSafeGutter(width: layout.hingeSafeGutterWidth)
                }

                // Left Book Leaf (or Right Leaf if Sidebar is shown instead of Inspector)
                NavigationStack {
                    destinationDetailView(
                        for: store.selectedDestination,
                        openTasksInlineInInspector: layout.shouldOpenTaskInlineInInspector
                    )
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            if !layout.showPersistentSidebar {
                                Button {
                                    IOSHaptics.lightTap()
                                    isSidebarDrawerPresented = true
                                } label: {
                                    Image(systemName: "sidebar.left")
                                }
                                .hoverEffect(.highlight)
                            }
                            syncStatusToolbarButton
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                withAnimation(.snappy(duration: 0.22)) {
                                    store.toggleInspector()
                                }
                            } label: {
                                Image(systemName: "sidebar.trailing")
                                    .foregroundStyle(layout.showSideBySideInspector ? IOSPalette.accentBlue : .primary)
                            }
                            .hoverEffect(.highlight)

                            workspaceOverflowMenu(includeSidebarToggle: false, includeInspectorToggle: false)
                        }
                    }
                }
                .frame(width: layout.leftCanvasWidth)

                if layout.showSideBySideInspector {
                    duoCreaseSafeGutter(width: layout.hingeSafeGutterWidth)

                    // Right Book Leaf: Live Workspace Inspector & Task Editor
                    IOSWorkspaceInspectorView(
                        store: store,
                        selectedInspectorTaskId: $inspectorSelectedTaskId,
                        onCloseInspector: {
                            withAnimation(.snappy(duration: 0.22)) {
                                store.toggleInspector()
                            }
                        }
                    )
                    .frame(width: layout.inspectorWidth)
                }
            }

            magicPlusFloatingButton(currentDestination: store.selectedDestination)
                .padding(.leading, max(20, layout.leftCanvasWidth - 76))
                .padding(.bottom, 22)
        }
    }

    // MARK: - 3. Half-Opened iPhone Duo Tabletop Posture (Top Overview / Bottom List)

    private func duoFoldableTabletopLayout(layout: IOSResolvedWorkspaceGeometry, totalHeight: CGFloat) -> some View {
        let topH = floor(totalHeight * 0.46)
        return VStack(spacing: 0) {
            if layout.showSideBySideInspector {
                IOSWorkspaceInspectorView(
                    store: store,
                    selectedInspectorTaskId: $inspectorSelectedTaskId,
                    onCloseInspector: { store.toggleInspector() }
                )
                .frame(height: topH)

                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 8)
            }

            ZStack(alignment: .bottomTrailing) {
                NavigationStack {
                    destinationDetailView(
                        for: store.selectedDestination,
                        openTasksInlineInInspector: layout.shouldOpenTaskInlineInInspector
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                isSidebarDrawerPresented = true
                            } label: {
                                Image(systemName: "sidebar.left")
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                store.toggleInspector()
                            } label: {
                                Image(systemName: "rectangle.split.1x2")
                            }
                        }
                    }
                }

                magicPlusFloatingButton(currentDestination: store.selectedDestination)
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
            }
        }
    }

    // MARK: - 4. Full iPadOS 2-Column Split View & 3-Column Desktop Pro Workspace

    private func iPadMultiColumnWorkspaceLayout(layout: IOSResolvedWorkspaceGeometry) -> some View {
        HStack(spacing: 0) {
            if layout.showPersistentSidebar {
                NavigationStack {
                    hubSidebarList(isCompactPhone: false, onPickedDestination: { dest in
                        store.selectedDestination = dest
                    })
                    .navigationTitle("Thingsbook")
                    .searchable(text: $searchText, prompt: store.tr("quick_find_placeholder"))
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            syncStatusToolbarButton
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                withAnimation(.snappy(duration: 0.22)) {
                                    store.preferences.sidebarVisible.toggle()
                                }
                            } label: {
                                Image(systemName: "sidebar.left")
                            }
                            .hoverEffect(.highlight)
                        }
                    }
                }
                .frame(width: layout.sidebarWidth)

                Divider()
            }

            // Center Canvas
            ZStack(alignment: .bottomTrailing) {
                NavigationStack {
                    destinationDetailView(
                        for: store.selectedDestination,
                        openTasksInlineInInspector: layout.shouldOpenTaskInlineInInspector
                    )
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            if !layout.showPersistentSidebar {
                                Button {
                                    if layout.autoCollapsedSidebarForInspector {
                                        isSidebarDrawerPresented = true
                                    } else {
                                        withAnimation(.snappy(duration: 0.22)) {
                                            store.preferences.sidebarVisible = true
                                        }
                                    }
                                } label: {
                                    Image(systemName: "sidebar.left")
                                }
                                .hoverEffect(.highlight)
                            }
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                store.geminiInitialTab = .brainDump
                                store.isGeminiSheetPresented = true
                            } label: {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(IOSPalette.accentBlue)
                            }
                            .hoverEffect(.highlight)

                            Button {
                                withAnimation(.snappy(duration: 0.22)) {
                                    store.toggleInspector()
                                }
                            } label: {
                                Image(systemName: "sidebar.trailing")
                                    .foregroundStyle(layout.showSideBySideInspector ? IOSPalette.accentBlue : .primary)
                            }
                            .hoverEffect(.highlight)

                            workspaceOverflowMenu(includeSidebarToggle: false, includeInspectorToggle: false)
                        }
                    }
                }

                magicPlusFloatingButton(currentDestination: store.selectedDestination)
                    .padding(.trailing, 24)
                    .padding(.bottom, 24)
            }
            .frame(width: layout.leftCanvasWidth)

            if layout.showSideBySideInspector {
                Divider()

                IOSWorkspaceInspectorView(
                    store: store,
                    selectedInspectorTaskId: $inspectorSelectedTaskId,
                    onCloseInspector: {
                        withAnimation(.snappy(duration: 0.22)) {
                            store.toggleInspector()
                        }
                    }
                )
                .frame(width: layout.inspectorWidth)
            }
        }
    }

    private func duoCreaseSafeGutter(width: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(uiColor: .secondarySystemBackground))
            Capsule()
                .fill(Color.secondary.opacity(0.28))
                .frame(width: 3, height: 42)
        }
        .frame(width: max(1, width))
    }

    // MARK: - Shared Sidebar / Hub List (with Drag-Drop & Open in New Window)

    @ViewBuilder
    private func hubSidebarList(
        isCompactPhone: Bool,
        onPickedDestination: ((NavigationDestination) -> Void)?
    ) -> some View {
        List {
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResultsSections(isCompactPhone: isCompactPhone)
            } else {
                if let update = store.availableUpdate {
                    Section {
                        Button {
                            store.settingsTab = .about
                            store.isSettingsPresented = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(IOSPalette.accentBlue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(store.trf("update_banner_title", update.versionString))
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(store.tr("update_banner_action_btn"))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                Section {
                    smartListRow(.inbox, count: store.inboxTasks.count, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                    smartListRow(.today, count: store.todayTotalBadgeCount, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                    smartListRow(.upcoming, count: store.upcomingTasks.count, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                    smartListRow(.anytime, count: store.anytimeTasks.count, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                    smartListRow(.someday, count: store.somedayTasks.count, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                    smartListRow(.logbook, count: 0, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                    smartListRow(.trash, count: store.trashedTasks.count + store.trashedProjects.count, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                }

                if store.showPerspectivesInSidebar || !store.sortedPerspectives.isEmpty {
                    Section {
                        ForEach(store.sortedPerspectives) { persp in
                            hubDestinationLink(.perspective(persp.id), isCompactPhone: isCompactPhone, onPicked: onPickedDestination) {
                                HStack(spacing: 12) {
                                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(IOSPalette.milestoneViolet)
                                        .frame(width: 24)
                                    Text(persp.title)
                                        .font(.system(size: 16, weight: .medium))
                                    Spacer()
                                    let count = store.tasksForPerspective(persp).count
                                    if count > 0 {
                                        Text("\(count)")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .contextMenu {
                                if isPadDevice {
                                    Button {
                                        openWindow(id: "workspace", value: SecondaryWorkspaceWindowSeed(destination: .perspective(persp.id)))
                                    } label: {
                                        Label(store.tr("macos_open_in_new_window"), systemImage: "macwindow.badge.plus")
                                    }
                                }
                                Button {
                                    store.editingPerspective = persp
                                    store.isPerspectiveEditorPresented = true
                                } label: {
                                    Label(store.tr("action_save"), systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    store.deletePerspective(persp.id)
                                } label: {
                                    Label(store.tr("action_delete"), systemImage: "trash")
                                }
                            }
                        }

                        Button {
                            store.editingPerspective = nil
                            store.isPerspectiveEditorPresented = true
                        } label: {
                            Label(store.tr("v30_perspective_new"), systemImage: "plus")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(IOSPalette.accentBlue)
                        }
                    } header: {
                        Text(store.tr("v30_perspectives_section"))
                    }
                }

                if !store.standaloneActiveProjects.isEmpty {
                    Section {
                        ForEach(store.standaloneActiveProjects) { project in
                            projectHubRow(project, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                        }
                    } header: {
                        HStack {
                            Text(store.tr("entity_projects"))
                            Spacer()
                            Button {
                                store.newProjectDefaultAreaId = nil
                                store.isNewProjectSheetPresented = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption.weight(.bold))
                            }
                        }
                    }
                }

                ForEach(store.areas) { area in
                    Section {
                        hubDestinationLink(.area(area.id), isCompactPhone: isCompactPhone, onPicked: onPickedDestination) {
                            HStack(spacing: 10) {
                                Image(systemName: "archivebox.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(IOSPalette.areaEmerald)
                                    .frame(width: 24)
                                Text(area.title)
                                    .font(.system(size: 16, weight: .bold))
                                if area.isPrivate {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                let looseCount = store.looseTasksForArea(area.id).count
                                if looseCount > 0 {
                                    Text("\(looseCount)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .dropDestination(for: String.self) { payloads, _ in
                            store.dropTasks(payloads, onto: .area(area.id))
                        }
                        .contextMenu {
                            if isPadDevice {
                                Button {
                                    openWindow(id: "workspace", value: SecondaryWorkspaceWindowSeed(destination: .area(area.id)))
                                } label: {
                                    Label(store.tr("macos_open_in_new_window"), systemImage: "macwindow.badge.plus")
                                }
                            }
                            Button {
                                store.newProjectDefaultAreaId = area.id
                                store.isNewProjectSheetPresented = true
                            } label: {
                                Label(store.tr("entity_new_project"), systemImage: "plus.circle")
                            }
                            Button {
                                store.editingArea = area
                            } label: {
                                Label(store.tr("areas_rename_label"), systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                try? store.database.deleteArea(area.id)
                                store.reloadSnapshot()
                                store.triggerImmediateCloudSync()
                            } label: {
                                Label(store.tr("action_delete"), systemImage: "trash")
                            }
                        }

                        if !collapsedAreaIds.contains(area.id) {
                            ForEach(store.projectsForArea(area.id)) { project in
                                projectHubRow(project, isCompactPhone: isCompactPhone, onPicked: onPickedDestination)
                                    .padding(.leading, 8)
                            }
                        }
                    } header: {
                        HStack {
                            Text(area.title)
                            Spacer()
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    if collapsedAreaIds.contains(area.id) {
                                        collapsedAreaIds.remove(area.id)
                                    } else {
                                        collapsedAreaIds.insert(area.id)
                                    }
                                }
                            } label: {
                                Image(systemName: collapsedAreaIds.contains(area.id) ? "chevron.right" : "chevron.down")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        store.newProjectDefaultAreaId = nil
                        store.isNewProjectSheetPresented = true
                    } label: {
                        Label(store.tr("entity_new_project"), systemImage: "plus.circle.fill")
                    }

                    Button {
                        store.isNewAreaSheetPresented = true
                    } label: {
                        Label(store.tr("entity_new_area"), systemImage: "archivebox.fill")
                    }

                    Button {
                        store.isWeeklyReviewPresented = true
                    } label: {
                        Label(store.tr("v2_weekly_review_title"), systemImage: "checkmark.seal.fill")
                    }

                    Button {
                        store.isSettingsPresented = true
                    } label: {
                        Label(store.tr("settings_title"), systemImage: "gearshape.fill")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func searchResultsSections(isCompactPhone: Bool) -> some View {
        let result = (try? store.database.searchQuickFind(rawQuery: searchText)) ?? (tasks: [TaskItem](), projects: [Project]())
        if !result.projects.isEmpty {
            Section(store.tr("entity_projects")) {
                ForEach(result.projects) { project in
                    projectHubRow(project, isCompactPhone: isCompactPhone, onPicked: nil)
                }
            }
        }
        Section(store.tr("entity_todos")) {
            if result.tasks.isEmpty {
                Text(store.tr("quick_find_no_results"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(result.tasks) { task in
                    IOSTaskRowView(
                        store: store,
                        task: task,
                        showProjectSubtitle: true,
                        isSelectedInInspector: inspectorSelectedTaskId == task.id && !isCompactPhone,
                        onTap: {
                            handleTaskActivated(task, openInline: !isCompactPhone && store.isInspectorVisible)
                        }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func smartListRow(
        _ smart: SmartView,
        count: Int,
        isCompactPhone: Bool,
        onPicked: ((NavigationDestination) -> Void)?
    ) -> some View {
        let dest = NavigationDestination.smartView(smart)
        hubDestinationLink(dest, isCompactPhone: isCompactPhone, onPicked: onPicked) {
            HStack(spacing: 12) {
                Image(systemName: smart.sfSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(IOSPalette.color(for: smart))
                    .frame(width: 26)

                Text(store.tr(smart.titleKey))
                    .font(.system(size: 16.5, weight: .medium))

                Spacer()

                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(smart == .today ? IOSPalette.todayStar : .secondary)
                }
            }
            .padding(.vertical, 2)
        }
        .dropDestination(for: String.self) { payloads, _ in
            store.dropTasks(payloads, onto: dest)
        }
        .contextMenu {
            if isPadDevice {
                Button {
                    openWindow(id: "workspace", value: SecondaryWorkspaceWindowSeed(destination: dest))
                } label: {
                    Label(store.tr("macos_open_in_new_window"), systemImage: "macwindow.badge.plus")
                }
            }
        }
    }

    @ViewBuilder
    private func projectHubRow(
        _ project: Project,
        isCompactPhone: Bool,
        onPicked: ((NavigationDestination) -> Void)?
    ) -> some View {
        let dest = NavigationDestination.project(project.id)
        hubDestinationLink(dest, isCompactPhone: isCompactPhone, onPicked: onPicked) {
            HStack(spacing: 11) {
                IOSProjectProgressRing(
                    progress: project.progress,
                    inProgressFraction: project.inProgressProgress,
                    size: 19
                )
                Text(project.title.isEmpty ? store.tr("entity_project") : project.title)
                    .font(.system(size: 15.5, weight: .regular))
                    .lineLimit(1)
                if project.isPrivate {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let openCount = max(0, project.totalTaskCount - project.completedTaskCount)
                if openCount > 0 {
                    Text("\(openCount)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 1)
        }
        .dropDestination(for: String.self) { payloads, _ in
            store.dropTasks(payloads, onto: dest)
        }
        .contextMenu {
            if isPadDevice {
                Button {
                    openWindow(id: "workspace", value: SecondaryWorkspaceWindowSeed(destination: dest))
                } label: {
                    Label(store.tr("macos_open_in_new_window"), systemImage: "macwindow.badge.plus")
                }
            }
            Button {
                store.editingProject = project
            } label: {
                Label(store.tr("action_save"), systemImage: "pencil")
            }
            Button {
                if let copy = try? store.database.duplicateProject(project.id, copySuffix: store.tr("v25_copy_suffix")) {
                    store.reloadSnapshot()
                    store.triggerImmediateCloudSync()
                    if isCompactPhone {
                        navPath = [.project(copy.id)]
                    } else {
                        store.selectedDestination = .project(copy.id)
                    }
                }
            } label: {
                Label(store.tr("action_duplicate_project"), systemImage: "doc.on.doc")
            }
            Button {
                store.saveProjectAsTemplate(project.id)
            } label: {
                Label(store.tr("v2_save_as_template"), systemImage: "square.on.square")
            }
            Button(role: .destructive) {
                store.deleteProjectWithUndo(project)
            } label: {
                Label(store.tr("action_delete"), systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func hubDestinationLink<LabelView: View>(
        _ destination: NavigationDestination,
        isCompactPhone: Bool,
        onPicked: ((NavigationDestination) -> Void)?,
        @ViewBuilder label: () -> LabelView
    ) -> some View {
        if isCompactPhone {
            NavigationLink(value: destination) {
                label()
            }
        } else {
            Button {
                IOSHaptics.selectionChanged()
                if let onPicked {
                    onPicked(destination)
                } else {
                    store.selectedDestination = destination
                }
            } label: {
                label()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .listRowBackground(
                store.selectedDestination == destination
                    ? IOSPalette.accentBlue.opacity(0.14)
                    : Color.clear
            )
        }
    }

    @ViewBuilder
    private func destinationDetailView(
        for destination: NavigationDestination,
        openTasksInlineInInspector: Bool
    ) -> some View {
        let onSelect: (TaskItem) -> Void = { task in
            handleTaskActivated(task, openInline: openTasksInlineInInspector)
        }
        switch destination {
        case .smartView(let smart):
            IOSSmartListDetailView(
                store: store,
                smartView: smart,
                selectedInspectorTaskId: openTasksInlineInInspector ? inspectorSelectedTaskId : nil,
                onSelectTask: onSelect,
                onNavigateToProject: { pid in
                    if openTasksInlineInInspector || isPadDevice {
                        store.selectedDestination = .project(pid)
                    } else {
                        navPath.append(.project(pid))
                    }
                }
            )
        case .project(let projectId):
            IOSProjectDetailView(
                store: store,
                projectId: projectId,
                onSelectTask: onSelect
            )
        case .area(let areaId):
            IOSAreaDetailView(
                store: store,
                areaId: areaId,
                onSelectTask: onSelect,
                onSelectProject: { pid in
                    if openTasksInlineInInspector || isPadDevice {
                        store.selectedDestination = .project(pid)
                    } else {
                        navPath.append(.project(pid))
                    }
                }
            )
        case .perspective(let perspId):
            IOSPerspectiveDetailView(
                store: store,
                perspectiveId: perspId,
                onSelectTask: onSelect
            )
        }
    }

    private func handleTaskActivated(_ task: TaskItem, openInline: Bool) {
        store.selectedTaskIds = [task.id]
        store.lastSelectedTaskId = task.id
        if openInline {
            IOSHaptics.selectionChanged()
            withAnimation(.snappy(duration: 0.2)) {
                inspectorSelectedTaskId = task.id
            }
        } else {
            sheetEditingTask = task
        }
    }

    private func workspaceOverflowMenu(includeSidebarToggle: Bool, includeInspectorToggle: Bool) -> some View {
        Menu {
            if isPadDevice {
                Button {
                    openWindow(id: "workspace", value: SecondaryWorkspaceWindowSeed(destination: store.selectedDestination))
                } label: {
                    Label(store.tr("macos_open_in_new_window"), systemImage: "macwindow.badge.plus")
                }
                Divider()
            }

            Button {
                store.newProjectDefaultAreaId = nil
                store.isNewProjectSheetPresented = true
            } label: {
                Label(store.tr("entity_new_project"), systemImage: "plus.circle")
            }

            Button {
                store.isNewAreaSheetPresented = true
            } label: {
                Label(store.tr("entity_new_area"), systemImage: "archivebox")
            }

            Button {
                store.isTemplatesSheetPresented = true
            } label: {
                Label(store.tr("v2_templates_title"), systemImage: "square.on.square")
            }

            Button {
                store.isWeeklyReviewPresented = true
            } label: {
                Label(store.tr("v2_weekly_review_title"), systemImage: "checkmark.seal")
            }

            Button {
                isManageTagsPresented = true
            } label: {
                Label(store.tr("entity_tags"), systemImage: "tag")
            }

            Divider()

            Button {
                store.isSettingsPresented = true
            } label: {
                Label(store.tr("settings_title"), systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .hoverEffect(.highlight)
    }

    private var syncStatusToolbarButton: some View {
        Button {
            if store.syncSnapshot.userId != nil {
                IOSHaptics.lightTap()
                store.syncNow()
            } else {
                store.settingsTab = .sync
                store.isSettingsPresented = true
            }
        } label: {
            HStack(spacing: 4) {
                switch store.syncSnapshot.status {
                case .syncing:
                    ProgressView()
                        .controlSize(.mini)
                case .synced:
                    Image(systemName: "icloud.fill")
                        .foregroundStyle(IOSPalette.logbookGreen)
                case .offline:
                    Image(systemName: store.preferences.localOnlyDbMode ? "internaldrive" : "icloud.slash")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .hoverEffect(.highlight)
    }

    private func magicPlusFloatingButton(currentDestination: NavigationDestination?) -> some View {
        Button {
            IOSHaptics.mediumTap()
            quickCaptureTarget = currentDestination ?? .smartView(.inbox)
            isQuickCaptureOpen = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [IOSPalette.accentBlue, Color(red: 0.16, green: 0.54, blue: 0.98)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: IOSPalette.accentBlue.opacity(0.42), radius: 12, x: 0, y: 6)
                )
        }
        .hoverEffect(.lift)
        .accessibilityLabel(store.tr("entity_new_todo"))
    }
}
