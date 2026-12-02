import AppIntents
import AppKit
import Foundation
import WidgetKit
import ThingsbookCore

@MainActor
public final class ThingsbookAppIntentsBridge {
    public static let shared = ThingsbookAppIntentsBridge()
    public weak var store: ThingsbookStore?
    private init() {}
}

public enum ThingsbookShortcutListEnum: String, AppEnum {
    case inbox
    case today
    case upcoming
    case anytime
    case someday
    case logbook

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Thingsbook List")
    }

    public static var caseDisplayRepresentations: [ThingsbookShortcutListEnum: DisplayRepresentation] {
        [
            .inbox: DisplayRepresentation(title: "Inbox", image: .init(systemName: "tray.fill")),
            .today: DisplayRepresentation(title: "Today", image: .init(systemName: "sun.max.fill")),
            .upcoming: DisplayRepresentation(title: "Planned", image: .init(systemName: "calendar")),
            .anytime: DisplayRepresentation(title: "Anytime", image: .init(systemName: "square.stack.3d.up.fill")),
            .someday: DisplayRepresentation(title: "Someday", image: .init(systemName: "archivebox.fill")),
            .logbook: DisplayRepresentation(title: "Logbook", image: .init(systemName: "checkmark.rectangle.stack.fill"))
        ]
    }
}

public enum ThingsbookCreateScheduleEnum: String, AppEnum {
    case inbox
    case today
    case evening
    case anytime
    case someday

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "When Schedule")
    }

    public static var caseDisplayRepresentations: [ThingsbookCreateScheduleEnum: DisplayRepresentation] {
        [
            .inbox: DisplayRepresentation(title: "Inbox"),
            .today: DisplayRepresentation(title: "Today"),
            .evening: DisplayRepresentation(title: "This Evening"),
            .anytime: DisplayRepresentation(title: "Anytime"),
            .someday: DisplayRepresentation(title: "Someday")
        ]
    }
}

public struct CreateThingsbookTodoIntent: AppIntent {
    public static var title: LocalizedStringResource = "Create Thingsbook To-Do"
    public static var description = IntentDescription("Creates a new To-Do in Thingsbook with optional notes, schedule, duration, and Private flag.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Title")
    public var title: String

    @Parameter(title: "Notes", default: "")
    public var notes: String

    @Parameter(title: "Schedule", default: .today)
    public var schedule: ThingsbookCreateScheduleEnum

    @Parameter(title: "Duration (Minutes)")
    public var durationMinutes: Int?

    @Parameter(title: "Private (Exclude from Work Capacity)", default: false)
    public var isPrivate: Bool

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            return .result(value: "", dialog: "Please provide a title for the To-Do.")
        }

        let targetSchedule: ScheduleState = {
            switch schedule {
            case .inbox: return .inbox
            case .today: return .today
            case .evening: return .thisEvening
            case .anytime: return .anytime
            case .someday: return .someday
            }
        }()
        let todayStartMs: Int64? = (targetSchedule == .today || targetSchedule == .thisEvening)
            ? DateEpochConverter.startOfDayMillis(for: Date())
            : nil
        let safeDur = durationMinutes.flatMap { $0 > 0 ? min(48_000, $0) : nil }

        if let store = ThingsbookAppIntentsBridge.shared.store, !store.isLocked {
            if var created = try? store.database.createTask(
                title: cleanTitle,
                notes: notes,
                scheduleState: targetSchedule,
                whenDate: todayStartMs,
                durationMinutes: safeDur
            ) {
                if isPrivate {
                    created.isPrivate = true
                    store.updateTask(created)
                }
                WidgetCenter.shared.reloadAllTimelines()
                return .result(value: created.id, dialog: "Added “\(cleanTitle)” to Thingsbook.")
            }
        }

        let db = try ThingsSQLiteDatabase()
        var created = try db.createTask(
            title: cleanTitle,
            notes: notes,
            scheduleState: targetSchedule,
            whenDate: todayStartMs,
            durationMinutes: safeDur
        )
        if isPrivate {
            created.isPrivate = true
            try? db.updateTask(created)
        }
        ThingsSQLiteDatabase.notifyExternalDatabaseMutated()
        WidgetCenter.shared.reloadAllTimelines()
        return .result(value: created.id, dialog: "Added “\(cleanTitle)” to Thingsbook.")
    }
}

public struct GetTodayTodosIntent: AppIntent {
    public static var title: LocalizedStringResource = "Get Today's Thingsbook To-Dos"
    public static var description = IntentDescription("Returns your open To-Dos scheduled for Today in Thingsbook.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let tasks: [TaskItem]
        if let store = ThingsbookAppIntentsBridge.shared.store, !store.isLocked {
            var seen = Set<String>()
            tasks = (store.todayDaytimeTasks + store.thisEveningTasks)
                .filter { !$0.isDeleted && $0.status == .open && seen.insert($0.id).inserted }
        } else {
            let db = try ThingsSQLiteDatabase()
            let snap = try db.loadWorkspaceSnapshot()
            var seen = Set<String>()
            tasks = (snap.todayDaytimeTasks + snap.thisEveningTasks)
                .filter { !$0.isDeleted && $0.status == .open && seen.insert($0.id).inserted }
        }

        let lines = tasks.map { item -> String in
            let clean = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = clean.isEmpty ? "Untitled To-Do" : clean
            if let dur = item.durationMinutes, dur > 0 {
                return "\(label) (\(TaskItem.formatHoursMinutes(dur)))"
            }
            return label
        }

        if lines.isEmpty {
            return .result(value: [], dialog: "You have no open To-Dos for Today.")
        }
        return .result(
            value: lines,
            dialog: "You have \(lines.count) open To-Do\(lines.count == 1 ? "" : "s") for Today."
        )
    }
}

public struct CompleteThingsbookTodoIntent: AppIntent {
    public static var title: LocalizedStringResource = "Complete Thingsbook To-Do"
    public static var description = IntentDescription("Marks a matching open To-Do in Thingsbook as completed.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Title or Task ID")
    public var query: String

    public init() {}

    public init(query: String) {
        self.query = query
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return .result(value: false, dialog: "Please specify a To-Do title or ID.")
        }

        if let store = ThingsbookAppIntentsBridge.shared.store, !store.isLocked {
            let match = store.allOpenTasks.first {
                $0.id == needle || $0.title.localizedCaseInsensitiveContains(needle)
            }
            if let match {
                store.toggleTaskCompletion(match)
                WidgetCenter.shared.reloadAllTimelines()
                return .result(value: true, dialog: "Completed “\(match.title)”.")
            }
        } else {
            let db = try ThingsSQLiteDatabase()
            let snap = try db.loadWorkspaceSnapshot()
            if let match = snap.allOpenTasks.first(where: {
                $0.id == needle || $0.title.localizedCaseInsensitiveContains(needle)
            }) {
                _ = try? db.setTaskStatus(taskId: match.id, status: .completed)
                ThingsSQLiteDatabase.notifyExternalDatabaseMutated()
                WidgetCenter.shared.reloadAllTimelines()
                return .result(value: true, dialog: "Completed “\(match.title)”.")
            }
        }
        return .result(value: false, dialog: "Could not find an open To-Do matching “\(needle)”.")
    }
}

public struct OpenThingsbookViewIntent: AppIntent {
    public static var title: LocalizedStringResource = "Open Thingsbook List"
    public static var description = IntentDescription("Opens Thingsbook directly to Inbox, Today, Planned, Anytime, Someday, or Logbook.")
    public static var openAppWhenRun: Bool = true

    @Parameter(title: "List", default: .today)
    public var targetList: ThingsbookShortcutListEnum

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let store = ThingsbookAppIntentsBridge.shared.store, !store.isLocked {
            let view: SmartView = {
                switch targetList {
                case .inbox: return .inbox
                case .today: return .today
                case .upcoming: return .upcoming
                case .anytime: return .anytime
                case .someday: return .someday
                case .logbook: return .logbook
                }
            }()
            store.selectedDestination = .smartView(view)
        }
        return .result()
    }
}

public struct StartThingsbookFocusIntent: AppIntent {
    public static var title: LocalizedStringResource = "Start Thingsbook Focus Timer"
    public static var description = IntentDescription("Starts the Thingsbook Focus Timer on a matching To-Do or your top Today To-Do.")
    public static var openAppWhenRun: Bool = true

    @Parameter(title: "Optional To-Do Title")
    public var taskQuery: String?

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApplication.shared.activate(ignoringOtherApps: true)
        guard let store = ThingsbookAppIntentsBridge.shared.store, !store.isLocked else {
            return .result(dialog: "Please unlock Thingsbook first.")
        }
        let trimmed = taskQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetTask: TaskItem?
        if !trimmed.isEmpty {
            targetTask = store.allOpenTasks.first {
                $0.id == trimmed || $0.title.localizedCaseInsensitiveContains(trimmed)
            }
        } else {
            targetTask = (store.todayDaytimeTasks + store.thisEveningTasks + store.allOpenTasks)
                .first { !$0.isDeleted && $0.status == .open }
        }
        guard let task = targetTask else {
            return .result(dialog: "No open To-Do found to focus on.")
        }
        store.startFocusTimer(for: task)
        return .result(dialog: "Started Focus Timer for “\(task.title)”.")
    }
}

public struct ThingsbookAppShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateThingsbookTodoIntent(),
            phrases: [
                "Add a To-Do in \(.applicationName)",
                "Create a task in \(.applicationName)"
            ],
            shortTitle: "New To-Do",
            systemImageName: "plus.circle.fill"
        )
        AppShortcut(
            intent: GetTodayTodosIntent(),
            phrases: [
                "What's on Today in \(.applicationName)",
                "Show my Today list in \(.applicationName)"
            ],
            shortTitle: "Today's To-Dos",
            systemImageName: "sun.max.fill"
        )
        AppShortcut(
            intent: OpenThingsbookViewIntent(),
            phrases: [
                "Open list in \(.applicationName)",
                "Show list in \(.applicationName)"
            ],
            shortTitle: "Open List",
            systemImageName: "sidebar.left"
        )
        AppShortcut(
            intent: StartThingsbookFocusIntent(),
            phrases: [
                "Start Focus Timer in \(.applicationName)"
            ],
            shortTitle: "Start Focus",
            systemImageName: "timer"
        )
    }
}
