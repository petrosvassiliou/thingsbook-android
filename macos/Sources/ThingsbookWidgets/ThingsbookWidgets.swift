import AppIntents
import Foundation
import SwiftUI
import WidgetKit
import ThingsbookCore

public struct CompleteWidgetTodoIntent: AppIntent {
    public static var title: LocalizedStringResource = "Complete To-Do"
    public static var description = IntentDescription("Completes a To-Do directly from a native Thingsbook macOS Widget.")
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
            ThingsSQLiteDatabase.notifyExternalDatabaseMutated()
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct ThingsbookWidgetSnapshotEntry: TimelineEntry {
    let date: Date
    let lang: AppLanguage
    let isPrivacyLocked: Bool
    let todayTasks: [TaskItem]
    let todayTotalCount: Int
    let todayCapacitySummary: String?
    let upcomingItems: [(task: TaskItem, dateLabel: String)]
    let upcomingTotalCount: Int
    let topProject: Project?
    let topProjectTasks: [TaskItem]
}

struct ThingsbookWidgetTimelineProvider: TimelineProvider {
    private static func resolveLanguage(_ code: String) -> AppLanguage {
        switch code.lowercased() {
        case "de": return .de
        case "fr": return .fr
        case "it": return .it
        case "es": return .es
        case "en": return .en
        default: return .system
        }
    }

    private static func samplePlaceholderEntry() -> ThingsbookWidgetSnapshotEntry {
        ThingsbookWidgetSnapshotEntry(
            date: Date(),
            lang: .system,
            isPrivacyLocked: false,
            todayTasks: [],
            todayTotalCount: 0,
            todayCapacitySummary: nil,
            upcomingItems: [],
            upcomingTotalCount: 0,
            topProject: nil,
            topProjectTasks: []
        )
    }

    func placeholder(in context: Context) -> ThingsbookWidgetSnapshotEntry {
        Self.samplePlaceholderEntry()
    }

    func getSnapshot(in context: Context, completion: @escaping (ThingsbookWidgetSnapshotEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ThingsbookWidgetSnapshotEntry>) -> Void) {
        let entry = loadEntry()
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry() -> ThingsbookWidgetSnapshotEntry {
        let bridge = ThingsSQLiteDatabase.loadWidgetStateBridge()
        let lang = Self.resolveLanguage(bridge.languageCode)
        if bridge.isPrivacyLocked {
            return ThingsbookWidgetSnapshotEntry(
                date: Date(),
                lang: lang,
                isPrivacyLocked: true,
                todayTasks: [],
                todayTotalCount: 0,
                todayCapacitySummary: nil,
                upcomingItems: [],
                upcomingTotalCount: 0,
                topProject: nil,
                topProjectTasks: []
            )
        }

        guard let db = try? ThingsSQLiteDatabase(),
              let snap = try? db.loadWorkspaceSnapshot() else {
            return Self.samplePlaceholderEntry()
        }

        var seenToday = Set<String>()
        let todayOpen = (snap.todayDaytimeTasks + snap.thisEveningTasks)
            .filter { !$0.isDeleted && $0.status == .open && seenToday.insert($0.id).inserted }

        let projsById = Dictionary(snap.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let areasById = Dictionary(snap.areas.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let workTasks = TaskItem.filterWorkCapacityTasks(todayOpen, projectsById: projsById, areasById: areasById)

        let cal = Calendar.current
        let sod = cal.startOfDay(for: Date())
        let nextSod = cal.date(byAdding: .day, value: 1, to: sod) ?? sod.addingTimeInterval(86_400)
        let breakdown = TodayCapacityCalculator.computeBreakdown(
            tasks: workTasks,
            calendarEvents: [],
            dayStartMillis: DateEpochConverter.startOfDayMillis(for: sod, calendar: cal),
            dayEndMillis: DateEpochConverter.startOfDayMillis(for: nextSod, calendar: cal),
            workdayStartMinutes: bridge.workdayStartMinutes,
            workdayEndMinutes: bridge.workdayEndMinutes,
            calendar: cal,
            weekendWorkMinutes: bridge.weekendWorkMinutes
        )
        let capacitySummary: String? = {
            if breakdown.plannedMinutes > 0 {
                return TaskItem.formatHoursMinutes(breakdown.plannedMinutes)
            }
            if breakdown.totalWorkdayMinutes > 0 {
                let freeFmt = TaskItem.formatHoursMinutes(breakdown.freeMinutes)
                return ThingsStrings.shared.format("v30_today_capacity_summary", lang: lang, "0m", freeFmt)
            }
            return nil
        }()

        let df = DateFormatter()
        df.locale = Locale(identifier: lang.resolvedCode)
        df.setLocalizedDateFormatFromTemplate("EEEdMMM")

        let upcomingOpen = snap.upcomingTasks
            .filter { !$0.isDeleted && $0.status == .open }
            .sorted { ($0.whenDate ?? $0.deadline ?? Int64.max) < ($1.whenDate ?? $1.deadline ?? Int64.max) }
        let upcomingMapped: [(task: TaskItem, dateLabel: String)] = upcomingOpen.prefix(8).map { task in
            if let ms = task.whenDate ?? task.deadline {
                let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
                return (task: task, dateLabel: df.string(from: date))
            }
            return (task: task, dateLabel: "")
        }

        let activeProject = snap.projects.first { !$0.isDeleted && $0.status == .active }
        let projTasks: [TaskItem]
        if let activeProject {
            let allCandidateTasks = snap.todayDaytimeTasks + snap.thisEveningTasks + snap.upcomingTasks + snap.anytimeTasks
            var seenProj = Set<String>()
            projTasks = allCandidateTasks
                .filter {
                    !$0.isDeleted && $0.status == .open && $0.projectId == activeProject.id && seenProj.insert($0.id).inserted
                }
                .sorted { $0.sortOrder < $1.sortOrder }
        } else {
            projTasks = []
        }

        return ThingsbookWidgetSnapshotEntry(
            date: Date(),
            lang: lang,
            isPrivacyLocked: false,
            todayTasks: Array(todayOpen.prefix(8)),
            todayTotalCount: todayOpen.count,
            todayCapacitySummary: capacitySummary,
            upcomingItems: upcomingMapped,
            upcomingTotalCount: upcomingOpen.count,
            topProject: activeProject,
            topProjectTasks: Array(projTasks.prefix(6))
        )
    }
}

private struct WidgetLockedPlaceholderView: View {
    let lang: AppLanguage

    var body: some View {
        VStack(spacing: 6) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.blue)
            Text(ThingsStrings.shared.text("app_lock_title", lang: lang))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct ThingsbookTodayWidgetView: View {
    let entry: ThingsbookWidgetSnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var maxRows: Int {
        switch family {
        case .systemSmall: return 3
        case .systemLarge: return 7
        default: return 4
        }
    }

    private func tr(_ key: String) -> String {
        ThingsStrings.shared.text(key, lang: entry.lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Link(destination: URL(string: "thingsbook://today")!) {
                    HStack(spacing: 5) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.yellow)
                        Text(tr("view_today"))
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let summary = entry.todayCapacitySummary, family != .systemSmall {
                    Text(summary)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.blue.opacity(0.13)))
                }
                Text("\(entry.todayTotalCount)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)

                Link(destination: URL(string: "thingsbook://quick-entry")!) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.blue)
                }
            }

            if entry.isPrivacyLocked {
                WidgetLockedPlaceholderView(lang: entry.lang)
            } else if entry.todayTasks.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 5) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(tr("empty_today"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Spacer()
                }
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.todayTasks.prefix(maxRows)) { task in
                        HStack(spacing: 6) {
                            Button(intent: CompleteWidgetTodoIntent(taskId: task.id)) {
                                Image(systemName: task.isInProgress ? "circle.lefthalf.filled" : "square")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(task.isInProgress ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            Link(destination: URL(string: "thingsbook://task?id=\(task.id)")!) {
                                HStack(spacing: 4) {
                                    if task.scheduleState == .thisEvening {
                                        Image(systemName: "moon.stars.fill")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.indigo)
                                    }
                                    Text(task.title.isEmpty ? tr("macos_untitled_todo") : task.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if family != .systemSmall, let dur = task.durationMinutes, dur > 0 {
                                        Text(TaskItem.formatHoursMinutes(dur))
                                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.secondary)
                                    }
                                }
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

struct ThingsbookUpcomingWidgetView: View {
    let entry: ThingsbookWidgetSnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var maxRows: Int {
        family == .systemLarge ? 7 : 4
    }

    private func tr(_ key: String) -> String {
        ThingsStrings.shared.text(key, lang: entry.lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Link(destination: URL(string: "thingsbook://upcoming")!) {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.red)
                        Text(tr("view_upcoming"))
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text("\(entry.upcomingTotalCount)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if entry.isPrivacyLocked {
                WidgetLockedPlaceholderView(lang: entry.lang)
            } else if entry.upcomingItems.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(tr("empty_view"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(entry.upcomingItems.prefix(maxRows)), id: \.task.id) { row in
                        HStack(spacing: 6) {
                            Button(intent: CompleteWidgetTodoIntent(taskId: row.task.id)) {
                                Image(systemName: row.task.isInProgress ? "circle.lefthalf.filled" : "square")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(row.task.isInProgress ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            Link(destination: URL(string: "thingsbook://task?id=\(row.task.id)")!) {
                                HStack(spacing: 6) {
                                    Text(row.task.title.isEmpty ? tr("macos_untitled_todo") : row.task.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    if !row.dateLabel.isEmpty {
                                        Text(row.dateLabel)
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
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
    let entry: ThingsbookWidgetSnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var maxRows: Int {
        family == .systemSmall ? 3 : 4
    }

    private func tr(_ key: String) -> String {
        ThingsStrings.shared.text(key, lang: entry.lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                let progress = entry.topProject?.progress ?? 0.0
                ZStack {
                    Circle()
                        .stroke(Color.blue.opacity(0.22), lineWidth: 2.5)
                        .frame(width: 14, height: 14)
                    Circle()
                        .trim(from: 0, to: CGFloat(progress))
                        .stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .frame(width: 14, height: 14)
                        .rotationEffect(.degrees(-90))
                }

                let destURL = entry.topProject.flatMap { URL(string: "thingsbook://project?id=\($0.id)") }
                    ?? URL(string: "thingsbook://anytime")!
                Link(destination: destURL) {
                    Text(entry.topProject?.title ?? tr("entity_project"))
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if let proj = entry.topProject, family != .systemSmall {
                    Text("\(proj.completedTaskCount)/\(proj.totalTaskCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            if entry.isPrivacyLocked {
                WidgetLockedPlaceholderView(lang: entry.lang)
            } else if entry.topProjectTasks.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text(tr("empty_view"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.topProjectTasks.prefix(maxRows)) { task in
                        HStack(spacing: 6) {
                            Button(intent: CompleteWidgetTodoIntent(taskId: task.id)) {
                                Image(systemName: task.isInProgress ? "circle.lefthalf.filled" : "square")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(task.isInProgress ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            Link(destination: URL(string: "thingsbook://task?id=\(task.id)")!) {
                                Text(task.title.isEmpty ? tr("macos_untitled_todo") : task.title)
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

struct ThingsbookTodayWidget: Widget {
    let kind: String = "ThingsbookTodayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ThingsbookWidgetTimelineProvider()) { entry in
            ThingsbookTodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("View and check off Today's To-Dos right from your Mac desktop.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ThingsbookUpcomingWidget: Widget {
    let kind: String = "ThingsbookUpcomingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ThingsbookWidgetTimelineProvider()) { entry in
            ThingsbookUpcomingWidgetView(entry: entry)
        }
        .configurationDisplayName("Planned")
        .description("Keep upcoming scheduled To-Dos and deadlines on your Mac desktop.")
        .supportedFamilies([.systemMedium, .systemLarge])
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
        ThingsbookUpcomingWidget()
        ThingsbookProjectWidget()
    }
}
