import SwiftUI
import ThingsbookCore
import UniformTypeIdentifiers

struct IOSProjectDetailView: View {
    @ObservedObject var store: ThingsbookStore
    let projectId: String
    let onSelectTask: (TaskItem) -> Void

    @State private var isAddHeadingAlertPresented = false
    @State private var newHeadingTitle = ""
    @State private var renamingHeading: Heading?
    @State private var renameHeadingText = ""
    @State private var showCompletedTasks = false
    @State private var exportedRoadmapURL: URL?
    @State private var isShareSheetPresented = false

    var body: some View {
        if let project = store.project(byId: projectId) {
            let mode = project.resolvedViewMode
            let headings = (store.headingsByProject[project.id] ?? [])
                .filter { !$0.isDeleted && !$0.isArchived }
                .sorted { $0.sortOrder < $1.sortOrder }
            let openTasks = store.filterTasksByActiveTag(store.tasksForProject(project.id))
            let completedTasks = store.completedTasksForProject(project.id)

            Group {
                switch mode {
                case .list:
                    projectListModeView(
                        project: project,
                        headings: headings,
                        openTasks: openTasks,
                        completedTasks: completedTasks
                    )
                case .board:
                    projectKanbanBoardView(
                        project: project,
                        headings: headings,
                        openTasks: openTasks
                    )
                case .roadmap:
                    projectRoadmapTimelineView(
                        project: project,
                        headings: headings,
                        openTasks: openTasks
                    )
                }
            }
            .navigationTitle(project.title)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Picker("", selection: Binding(
                        get: { project.resolvedViewMode },
                        set: { store.setProjectViewMode(project.id, mode: $0) }
                    )) {
                        Image(systemName: "list.bullet").tag(ProjectViewMode.list)
                        Image(systemName: "rectangle.split.3x1").tag(ProjectViewMode.board)
                        Image(systemName: "chart.bar.xaxis").tag(ProjectViewMode.roadmap)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)

                    Menu {
                        Button {
                            newHeadingTitle = ""
                            isAddHeadingAlertPresented = true
                        } label: {
                            Label(store.tr("entity_new_heading"), systemImage: "plus.rectangle.on.folder")
                        }

                        Button {
                            store.editingProject = project
                        } label: {
                            Label(store.tr("action_save"), systemImage: "pencil")
                        }

                        Button {
                            exportAndShareRoadmapPDF(project: project, headings: headings, tasks: openTasks)
                        } label: {
                            Label(store.tr("v30_roadmap_export_pdf"), systemImage: "doc.richtext")
                        }

                        Button {
                            store.saveProjectAsTemplate(project.id)
                        } label: {
                            Label(store.tr("v2_save_as_template"), systemImage: "square.on.square")
                        }

                        Button {
                            store.requestCompleteProject(project)
                            store.confirmCompleteProject(project, completeOpenTasks: true)
                        } label: {
                            Label(store.tr("macos_complete_project"), systemImage: "checkmark.circle")
                        }

                        Divider()

                        Button(role: .destructive) {
                            store.deleteProjectWithUndo(project)
                        } label: {
                            Label(store.tr("macos_delete_project"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .alert(store.tr("entity_new_heading"), isPresented: $isAddHeadingAlertPresented) {
                TextField(store.tr("entity_heading"), text: $newHeadingTitle)
                Button(store.tr("action_cancel"), role: .cancel) {}
                Button(store.tr("macos_action_add")) {
                    let clean = newHeadingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    _ = try? store.database.createHeading(projectId: project.id, title: clean)
                    store.reloadSnapshot()
                    store.triggerImmediateCloudSync()
                }
            }
            .alert(store.tr("entity_heading"), isPresented: Binding(
                get: { renamingHeading != nil },
                set: { if !$0 { renamingHeading = nil } }
            )) {
                TextField(store.tr("entity_heading"), text: $renameHeadingText)
                Button(store.tr("action_cancel"), role: .cancel) { renamingHeading = nil }
                Button(store.tr("action_save")) {
                    if var heading = renamingHeading {
                        let clean = renameHeadingText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            heading.title = clean
                            try? store.database.updateHeading(heading)
                            store.reloadSnapshot()
                            store.triggerImmediateCloudSync()
                        }
                    }
                    renamingHeading = nil
                }
            }
            .sheet(isPresented: $isShareSheetPresented) {
                if let url = exportedRoadmapURL {
                    IOSActivityShareView(items: [url])
                }
            }
        } else {
            ContentUnavailableView(
                store.tr("entity_project"),
                systemImage: "folder",
                description: Text(store.tr("empty_view"))
            )
        }
    }

    // MARK: - 1. List Mode

    @ViewBuilder
    private func projectListModeView(
        project: Project,
        headings: [Heading],
        openTasks: [TaskItem],
        completedTasks: [TaskItem]
    ) -> some View {
        let headingIdSet = Set(headings.map(\.id))
        let unheaded = openTasks.filter { $0.headingId == nil || !headingIdSet.contains($0.headingId!) }

        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        IOSProjectProgressRing(
                            progress: project.progress,
                            inProgressFraction: project.inProgressProgress,
                            size: 28
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(project.completedTaskCount)/\(project.totalTaskCount) \(store.tr("entity_todos"))")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            if let dl = project.deadline {
                                let dStr = DateFormatter.localizedString(
                                    from: DateEpochConverter.date(fromMillis: dl),
                                    dateStyle: .medium,
                                    timeStyle: .none
                                )
                                Label(dStr, systemImage: "flag.fill")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(IOSPalette.deadlineRed)
                            }
                        }
                        Spacer()
                        Button {
                            store.editingProject = project
                        } label: {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if !project.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(project.notes)
                            .font(.system(size: 14.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            if !unheaded.isEmpty || headings.isEmpty {
                Section {
                    if unheaded.isEmpty {
                        Text(store.tr("empty_view"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(unheaded) { task in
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

            ForEach(headings) { heading in
                let isCollapsed = store.collapsedHeadingIds.contains(heading.id)
                let phaseTasks = openTasks.filter { $0.headingId == heading.id }

                Section {
                    if !isCollapsed {
                        ForEach(phaseTasks) { task in
                            IOSTaskRowView(
                                store: store,
                                task: task,
                                showProjectSubtitle: false,
                                showWhenBadge: true,
                                onTap: { onSelectTask(task) }
                            )
                        }

                        Button {
                            IOSHaptics.lightTap()
                            if let created = try? store.database.createTask(
                                title: "",
                                scheduleState: .anytime,
                                projectId: project.id,
                                headingId: heading.id
                            ) {
                                store.reloadSnapshot()
                                store.triggerImmediateCloudSync()
                                onSelectTask(created)
                            }
                        } label: {
                            Label(store.tr("entity_new_todo"), systemImage: "plus")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(IOSPalette.accentBlue)
                        }
                    }
                } header: {
                    HStack {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                if isCollapsed {
                                    store.collapsedHeadingIds.remove(heading.id)
                                } else {
                                    store.collapsedHeadingIds.insert(heading.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.caption2.weight(.bold))
                                Text(heading.title)
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(IOSPalette.accentBlue)
                                Text("(\(phaseTasks.count))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Menu {
                            Button {
                                renameHeadingText = heading.title
                                renamingHeading = heading
                            } label: {
                                Label(store.tr("action_save"), systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                try? store.database.deleteHeading(heading.id)
                                store.reloadSnapshot()
                                store.triggerImmediateCloudSync()
                            } label: {
                                Label(store.tr("action_delete"), systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if !completedTasks.isEmpty {
                Section {
                    DisclosureGroup(
                        "\(store.tr("view_logbook")) (\(completedTasks.count))",
                        isExpanded: $showCompletedTasks
                    ) {
                        ForEach(completedTasks) { task in
                            IOSTaskRowView(
                                store: store,
                                task: task,
                                showProjectSubtitle: false,
                                onTap: { onSelectTask(task) }
                            )
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - 2. Kanban Board Mode

    @ViewBuilder
    private func projectKanbanBoardView(
        project: Project,
        headings: [Heading],
        openTasks: [TaskItem]
    ) -> some View {
        let headingIds = Set(headings.map(\.id))
        let unheaded = openTasks.filter { $0.headingId == nil || !headingIds.contains($0.headingId!) }

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                kanbanColumnCard(
                    title: store.tr("v30_board_ungrouped_column"),
                    tasks: unheaded,
                    project: project,
                    heading: nil,
                    allHeadings: headings
                )

                ForEach(headings) { heading in
                    let colTasks = openTasks.filter { $0.headingId == heading.id }
                    kanbanColumnCard(
                        title: heading.title,
                        tasks: colTasks,
                        project: project,
                        heading: heading,
                        allHeadings: headings
                    )
                }

                Button {
                    newHeadingTitle = ""
                    isAddHeadingAlertPresented = true
                } label: {
                    Label(store.tr("v30_board_add_phase"), systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.secondary.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
    }

    private func kanbanColumnCard(
        title: String,
        tasks: [TaskItem],
        project: Project,
        heading: Heading?,
        allHeadings: [Heading]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Text("\(tasks.count)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.14)))
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(tasks) { task in
                        VStack(alignment: .leading, spacing: 6) {
                            IOSTaskRowView(
                                store: store,
                                task: task,
                                showProjectSubtitle: false,
                                showWhenBadge: true,
                                onTap: { onSelectTask(task) }
                            )

                            if !allHeadings.isEmpty {
                                Menu {
                                    Button(store.tr("v30_board_ungrouped_column")) {
                                        var copy = task
                                        copy.headingId = nil
                                        store.updateTask(copy)
                                    }
                                    ForEach(allHeadings) { targetH in
                                        Button(targetH.title) {
                                            var copy = task
                                            copy.headingId = targetH.id
                                            store.updateTask(copy)
                                        }
                                    }
                                } label: {
                                    Label(store.tr("action_move"), systemImage: "arrow.left.arrow.right")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        )
                    }
                }
            }

            Button {
                if let created = try? store.database.createTask(
                    title: "",
                    scheduleState: .anytime,
                    projectId: project.id,
                    headingId: heading?.id
                ) {
                    store.reloadSnapshot()
                    store.triggerImmediateCloudSync()
                    onSelectTask(created)
                }
            } label: {
                Label(store.tr("entity_new_todo"), systemImage: "plus")
                    .font(.system(size: 13.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(width: 288)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .systemGroupedBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
        .dropDestination(for: String.self) { payloads, _ in
            store.dropTasksIntoProjectSection(
                payloads,
                projectId: project.id,
                headingId: heading?.id
            )
        }
    }

    // MARK: - 3. Gantt Roadmap Mode

    @ViewBuilder
    private func projectRoadmapTimelineView(
        project: Project,
        headings: [Heading],
        openTasks: [TaskItem]
    ) -> some View {
        let todayMs = DateEpochConverter.startOfDayMillis(for: Date())
        let layout = ProjectRoadmapEngine.buildLayout(
            project: project,
            headings: headings,
            tasks: openTasks,
            todayMillis: todayMs
        )

        List {
            Section {
                HStack {
                    Button {
                        exportAndShareRoadmapPDF(project: project, headings: headings, tasks: openTasks)
                    } label: {
                        Label(store.tr("v30_roadmap_export_pdf"), systemImage: "square.and.arrow.up")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Spacer()

                    Text("\(layout.totalDays)d")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if !layout.generalTaskBars.isEmpty {
                Section(store.tr("v30_board_ungrouped_column")) {
                    ForEach(layout.generalTaskBars) { bar in
                        roadmapTaskBarRow(bar)
                    }
                }
            }

            ForEach(headings) { heading in
                let bars = layout.taskBarsByHeading[heading.id] ?? []
                Section(heading.title) {
                    if let pBar = layout.phaseBar(for: heading.id) {
                        HStack {
                            Image(systemName: "calendar.day.timeline.left")
                                .foregroundStyle(IOSPalette.accentBlue)
                            Text(Self.epochRangeLabel(start: pBar.startEpochDay, end: pBar.endEpochDay))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(IOSPalette.accentBlue)
                            Spacer()
                            Button("-1d") { store.shiftHeadingRoadmapDates(heading, deltaDays: -1) }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            Button("+1d") { store.shiftHeadingRoadmapDates(heading, deltaDays: 1) }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }

                    ForEach(bars) { bar in
                        roadmapTaskBarRow(bar)
                    }
                }
            }

            if !layout.unscheduledTasks.isEmpty {
                Section {
                    ForEach(layout.unscheduledTasks) { task in
                        IOSTaskRowView(
                            store: store,
                            task: task,
                            showProjectSubtitle: false,
                            onTap: { onSelectTask(task) }
                        )
                    }
                } header: {
                    Text(store.tr("v30_roadmap_unscheduled_section"))
                } footer: {
                    Text(store.tr("v30_roadmap_unscheduled_hint"))
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func roadmapTaskBarRow(_ bar: RoadmapTaskBar) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if bar.isMilestone {
                    Text("◆")
                        .foregroundStyle(IOSPalette.milestoneViolet)
                }
                Text(bar.task.title.isEmpty ? store.tr("macos_untitled_todo") : bar.task.title)
                    .font(.system(size: 15, weight: bar.isMilestone ? .semibold : .medium))
                    .onTapGesture { onSelectTask(bar.task) }
                Spacer()
                Button("-1d") { store.shiftTaskRoadmapDates(bar.task, deltaDays: -1) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("+1d") { store.shiftTaskRoadmapDates(bar.task, deltaDays: 1) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            Text(Self.epochRangeLabel(start: bar.startEpochDay, end: bar.endEpochDay))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(bar.isMilestone ? IOSPalette.milestoneViolet : IOSPalette.accentBlue)
        }
        .padding(.vertical, 2)
    }

    private func exportAndShareRoadmapPDF(project: Project, headings: [Heading], tasks: [TaskItem]) {
        let todayMs = DateEpochConverter.startOfDayMillis(for: Date())
        let layout = ProjectRoadmapEngine.buildLayout(
            project: project,
            headings: headings,
            tasks: tasks,
            todayMillis: todayMs
        )
        guard let pdfData = ProjectRoadmapExporter.exportRoadmapPDFData(
            project: project,
            headings: headings,
            layout: layout,
            generalLabel: store.tr("v30_board_ungrouped_column"),
            todayLabel: store.tr("view_today"),
            locale: store.preferences.language.locale
        ) else {
            return
        }
        let safeName = project.title
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName.isEmpty ? "Roadmap" : safeName)-Roadmap.pdf")
        try? pdfData.write(to: fileURL, options: .atomic)
        exportedRoadmapURL = fileURL
        isShareSheetPresented = true
    }

    private static func epochRangeLabel(start: Int, end: Int) -> String {
        let df = DateFormatter()
        df.setLocalizedDateFormatFromTemplate("d MMM")
        let s = df.string(from: DateEpochConverter.date(fromEpochDay: start))
        if start == end { return s }
        let e = df.string(from: DateEpochConverter.date(fromEpochDay: end))
        return "\(s) → \(e)"
    }
}

struct IOSActivityShareView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
