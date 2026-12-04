import SwiftUI
import ThingsbookCore

struct IOSRootNavigationView: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var navPath: [NavigationDestination] = []
    @State private var splitSelection: NavigationDestination? = .smartView(.today)
    @State private var searchText = ""
    @State private var editingTask: TaskItem?
    @State private var isQuickCaptureOpen = false
    @State private var quickCaptureTarget: NavigationDestination?
    @State private var collapsedAreaIds: Set<String> = []
    @State private var isManageTagsPresented = false

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                iPadSplitLayout
            } else {
                iPhoneHubStackLayout
            }
        }
        .sheet(item: $editingTask) { task in
            IOSTaskDetailSheet(store: store, initialTask: task)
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

    // MARK: - iPhone NavigationStack Hub + Detail + Magic Plus

    private var iPhoneHubStackLayout: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationStack(path: $navPath) {
                hubSidebarList(isCompactPhone: true)
                    .navigationTitle("Thingsbook")
                    .searchable(text: $searchText, prompt: store.tr("quick_find_placeholder"))
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            syncStatusToolbarButton
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                IOSHaptics.lightTap()
                                store.geminiInitialTab = .brainDump
                                store.isGeminiSheetPresented = true
                            } label: {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(IOSPalette.accentBlue)
                            }

                            Menu {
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
                        }
                    }
                    .navigationDestination(for: NavigationDestination.self) { destination in
                        destinationDetailView(for: destination)
                            .onAppear {
                                store.selectedDestination = destination
                            }
                    }
            }

            magicPlusFloatingButton(currentDestination: navPath.last)
                .padding(.trailing, 20)
                .padding(.bottom, 22)
        }
    }

    // MARK: - iPad Split View

    private var iPadSplitLayout: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationSplitView {
                hubSidebarList(isCompactPhone: false)
                    .navigationTitle("Thingsbook")
                    .searchable(text: $searchText, prompt: store.tr("quick_find_placeholder"))
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            syncStatusToolbarButton
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            HStack(spacing: 12) {
                                Button {
                                    store.isGeminiSheetPresented = true
                                } label: {
                                    Image(systemName: "sparkles")
                                }
                                Button {
                                    store.isSettingsPresented = true
                                } label: {
                                    Image(systemName: "gearshape")
                                }
                            }
                        }
                    }
            } detail: {
                NavigationStack {
                    destinationDetailView(for: splitSelection ?? store.selectedDestination)
                }
            }
            .onChange(of: splitSelection) { _, newValue in
                if let newValue {
                    store.selectedDestination = newValue
                }
            }

            magicPlusFloatingButton(currentDestination: splitSelection ?? store.selectedDestination)
                .padding(.trailing, 26)
                .padding(.bottom, 26)
        }
    }

    // MARK: - Sidebar / Home Hub List

    @ViewBuilder
    private func hubSidebarList(isCompactPhone: Bool) -> some View {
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
                    smartListRow(.inbox, count: store.inboxTasks.count, isCompactPhone: isCompactPhone)
                    smartListRow(.today, count: store.todayTotalBadgeCount, isCompactPhone: isCompactPhone)
                    smartListRow(.upcoming, count: store.upcomingTasks.count, isCompactPhone: isCompactPhone)
                    smartListRow(.anytime, count: store.anytimeTasks.count, isCompactPhone: isCompactPhone)
                    smartListRow(.someday, count: store.somedayTasks.count, isCompactPhone: isCompactPhone)
                    smartListRow(.logbook, count: 0, isCompactPhone: isCompactPhone)
                    smartListRow(.trash, count: store.trashedTasks.count + store.trashedProjects.count, isCompactPhone: isCompactPhone)
                }

                if store.showPerspectivesInSidebar || !store.sortedPerspectives.isEmpty {
                    Section {
                        ForEach(store.sortedPerspectives) { persp in
                            hubDestinationLink(.perspective(persp.id), isCompactPhone: isCompactPhone) {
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
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    store.deletePerspective(persp.id)
                                } label: {
                                    Label(store.tr("action_delete"), systemImage: "trash")
                                }
                                Button {
                                    store.editingPerspective = persp
                                    store.isPerspectiveEditorPresented = true
                                } label: {
                                    Label(store.tr("action_save"), systemImage: "pencil")
                                }
                                .tint(IOSPalette.accentBlue)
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
                            projectHubRow(project, isCompactPhone: isCompactPhone)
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
                        hubDestinationLink(.area(area.id), isCompactPhone: isCompactPhone) {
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
                        .contextMenu {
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
                                projectHubRow(project, isCompactPhone: isCompactPhone)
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
                    projectHubRow(project, isCompactPhone: isCompactPhone)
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
                        onTap: { editingTask = task }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func smartListRow(_ smart: SmartView, count: Int, isCompactPhone: Bool) -> some View {
        hubDestinationLink(.smartView(smart), isCompactPhone: isCompactPhone) {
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
    }

    @ViewBuilder
    private func projectHubRow(_ project: Project, isCompactPhone: Bool) -> some View {
        hubDestinationLink(.project(project.id), isCompactPhone: isCompactPhone) {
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
        .contextMenu {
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
                        splitSelection = .project(copy.id)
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
        @ViewBuilder label: () -> LabelView
    ) -> some View {
        if isCompactPhone {
            NavigationLink(value: destination) {
                label()
            }
        } else {
            Button {
                splitSelection = destination
            } label: {
                label()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(
                splitSelection == destination
                    ? IOSPalette.accentBlue.opacity(0.14)
                    : Color.clear
            )
        }
    }

    @ViewBuilder
    private func destinationDetailView(for destination: NavigationDestination) -> some View {
        switch destination {
        case .smartView(let smart):
            IOSSmartListDetailView(
                store: store,
                smartView: smart,
                onSelectTask: { editingTask = $0 },
                onNavigateToProject: { pid in
                    if horizontalSizeClass == .regular {
                        splitSelection = .project(pid)
                    } else {
                        navPath.append(.project(pid))
                    }
                }
            )
        case .project(let projectId):
            IOSProjectDetailView(
                store: store,
                projectId: projectId,
                onSelectTask: { editingTask = $0 }
            )
        case .area(let areaId):
            IOSAreaDetailView(
                store: store,
                areaId: areaId,
                onSelectTask: { editingTask = $0 },
                onSelectProject: { pid in
                    if horizontalSizeClass == .regular {
                        splitSelection = .project(pid)
                    } else {
                        navPath.append(.project(pid))
                    }
                }
            )
        case .perspective(let perspId):
            IOSPerspectiveDetailView(
                store: store,
                perspectiveId: perspId,
                onSelectTask: { editingTask = $0 }
            )
        }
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
        .accessibilityLabel(store.tr("entity_new_todo"))
    }
}
