import AppIntents
import Foundation
import SwiftUI
import WidgetKit
import ThingsbookCore

public struct CompleteWidgetTodoIntent: AppIntent {
    public static var title: LocalizedStringResource = "Complete To-Do"
    public static var description = IntentDescription("Completes a To-Do directly from a Thingsbook Desktop Widget.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Task ID")
    public var taskId: String

    public init() {
        self.taskId = ""
    }

    public init(taskId: String) {
        self.taskId = taskId
    }

    public func perform() async throws -> some IntentResult {
        let trimmed = taskId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .result() }
        if let db = try? ThingsSQLiteDatabase() {
            _ = try? db.setTaskStatus(taskId: trimmed, status: .completed)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct TodayWidgetSnapshotEntry: TimelineEntry {
    let date: Date
    let tasks: [TaskItem]
    let totalCount: Int
    let plannedSummary: String?
    let topProjectTitle: String?
    let topProjectProgress: Double
    let topProjectTasks: [TaskItem]
}

struct ThingsbookWidgetTimelineProvider: TimelineProvider {
    private static func samplePlaceholderEntry() -> TodayWidgetSnapshotEntry {
        TodayWidgetSnapshotEntry(
            date: Date(),
            tasks: [],
            totalCount: 0,
            plannedSummary: nil,
            topProjectTitle: "Thingsbook",
            topProjectProgress: 0.6,
            topProjectTasks: []
        )
    }

    func placeholder(in context: Context) -> TodayWidgetSnapshotEntry {
        Self.samplePlaceholderEntry()
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetSnapshotEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetSnapshotEntry>) -> Void) {
        let entry = loadEntry()
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry() -> TodayWidgetSnapshotEntry {
        guard let db = try? ThingsSQLiteDatabase(),
              let snap = try? db.loadWorkspaceSnapshot() else {
            return Self.samplePlaceholderEntry()
        }
        var seen = Set<String>()
        let todayOpen = (snap.todayDaytimeTasks + snap.thisEveningTasks)
            .filter { !$0.isDeleted && $0.status == .open && seen.insert($0.id).inserted }
        let projsById = Dictionary(snap.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let areasById = Dictionary(snap.areas.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let workTasks = TaskItem.filterWorkCapacityTasks(todayOpen, projectsById: projsById, areasById: areasById)
        let plannedMins = workTasks.reduce(0) { acc, item in
            acc + max(0, item.durationMinutes ?? (item.scheduledStartMinutes != nil ? 30 : 0))
        }
        let summary = plannedMins > 0 ? TaskItem.formatHoursMinutes(plannedMins) : nil

        let activeProject = snap.projects.first { !$0.isDeleted && $0.status == .active }
        let projTasks: [TaskItem]
        if let activeProject {
            projTasks = snap.allOpenTasks
                .filter { !$0.isDeleted && $0.status == .open && $0.projectId == activeProject.id }
                .sorted { $0.sortOrder < $1.sortOrder }
        } else {
            projTasks = []
        }

        return TodayWidgetSnapshotEntry(
            date: Date(),
            tasks: Array(todayOpen.prefix(6)),
            totalCount: todayOpen.count,
            plannedSummary: summary,
            topProjectTitle: activeProject?.title,
            topProjectProgress: activeProject?.progress ?? 0.0,
            topProjectTasks: Array(projTasks.prefix(5))
        )
    }
}

struct ThingsbookTodayWidgetView: View {
    let entry: TodayWidgetSnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var maxRows: Int {
        switch family {
        case .systemSmall: return 3
        case .systemLarge: return 6
        default: return 4
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.yellow)
                Text("Today")
                    .font(.system(size: 13.5, weight: .bold))
                Spacer()
                if let summary = entry.plannedSummary, family != .systemSmall {
                    Text(summary)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.blue.opacity(0.14)))
                }
                Text("\(entry.totalCount)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if entry.tasks.isEmpty {
                Spacer()
                Text("All clear for Today")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.tasks.prefix(maxRows)) { task in
                        HStack(spacing: 6) {
                            Button(intent: CompleteWidgetTodoIntent(taskId: task.id)) {
                                Image(systemName: task.isInProgress ? "circle.lefthalf.filled" : "square")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(task.isInProgress ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            Link(destination: URL(string: "thingsbook://today")!) {
                                Text(task.title.isEmpty ? "New To-Do" : task.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct ThingsbookProjectWidgetView: View {
    let entry: TodayWidgetSnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                ZStack {
                    Circle()
                        .stroke(Color.blue.opacity(0.22), lineWidth: 2.5)
                        .frame(width: 14, height: 14)
                    Circle()
                        .trim(from: 0, to: CGFloat(entry.topProjectProgress))
                        .stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .frame(width: 14, height: 14)
                        .rotationEffect(.degrees(-90))
                }
                Text(entry.topProjectTitle ?? "Projects")
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                Spacer()
            }

            if entry.topProjectTasks.isEmpty {
                Spacer()
                Text("No open project actions")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.topProjectTasks.prefix(4)) { task in
                        HStack(spacing: 6) {
                            Button(intent: CompleteWidgetTodoIntent(taskId: task.id)) {
                                Image(systemName: task.isInProgress ? "circle.lefthalf.filled" : "square")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(task.isInProgress ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            Text(task.title.isEmpty ? "New To-Do" : task.title)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct ThingsbookTodayWidget: Widget {
    let kind: String = "ThingsbookTodayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ThingsbookWidgetTimelineProvider()) { entry in
            ThingsbookTodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's Focus")
        .description("View and check off Today's To-Dos right from your Mac desktop.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ThingsbookProjectWidget: Widget {
    let kind: String = "ThingsbookProjectWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ThingsbookWidgetTimelineProvider()) { entry in
            ThingsbookProjectWidgetView(entry: entry)
        }
        .configurationDisplayName("Active Project")
        .description("Track progress and complete next actions in your top active project.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct ThingsbookWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ThingsbookTodayWidget()
        ThingsbookProjectWidget()
    }
}
