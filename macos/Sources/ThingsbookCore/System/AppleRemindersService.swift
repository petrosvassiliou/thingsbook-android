import EventKit
import Foundation

public struct AppleReminderListInfo: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct AppleReminderCandidate: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var listId: String
    public var listTitle: String
    public var title: String
    public var notes: String
    public var urlString: String
    public var dueEpochMillis: Int64?

    public init(
        id: String,
        listId: String,
        listTitle: String = "",
        title: String,
        notes: String = "",
        urlString: String = "",
        dueEpochMillis: Int64? = nil
    ) {
        self.id = id
        self.listId = listId
        self.listTitle = listTitle
        self.title = title
        self.notes = notes
        self.urlString = urlString
        self.dueEpochMillis = dueEpochMillis
    }

    public var composedMarkdownNotes: String {
        var parts: [String] = []
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanNotes.isEmpty {
            parts.append(cleanNotes)
        }
        let cleanURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanURL.isEmpty {
            parts.append("[🔗 \(cleanURL)](\(cleanURL))")
        }
        return parts.joined(separator: "\n\n")
    }
}

public struct AppleRemindersConfigEnvelope: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var selectedListId: String
    public var selectedListTitle: String
    public var autoImportToInbox: Bool
    public var postImportAction: GoogleTasksPostImportAction
    public var importedReminderIds: [String]
    public var dismissedReminderIds: [String]
    public var updatedAt: Int64

    public init(
        isEnabled: Bool = false,
        selectedListId: String = "@default",
        selectedListTitle: String = "",
        autoImportToInbox: Bool = false,
        postImportAction: GoogleTasksPostImportAction = .complete,
        importedReminderIds: [String] = [],
        dismissedReminderIds: [String] = [],
        updatedAt: Int64 = 0
    ) {
        self.isEnabled = isEnabled
        let cleanId = selectedListId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.selectedListId = cleanId.isEmpty ? "@default" : cleanId
        self.selectedListTitle = selectedListTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.autoImportToInbox = autoImportToInbox
        self.postImportAction = postImportAction
        self.importedReminderIds = GoogleTasksConfigEnvelope.capDeduplicated(importedReminderIds, limit: 2_000)
        self.dismissedReminderIds = GoogleTasksConfigEnvelope.capDeduplicated(dismissedReminderIds, limit: 1_000)
        self.updatedAt = updatedAt
    }
}

public final class AppleRemindersService: @unchecked Sendable {
    public static let shared = AppleRemindersService()
    private static let defaultsKey = "thingsbook_macos_apple_reminders_config_v1"

    private let eventStore = EKEventStore()

    private init() {}

    public static func loadLocalConfig(defaults: UserDefaults = .standard) -> AppleRemindersConfigEnvelope {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(AppleRemindersConfigEnvelope.self, from: data) else {
            return AppleRemindersConfigEnvelope()
        }
        return decoded
    }

    public static func saveLocalConfig(_ config: AppleRemindersConfigEnvelope, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    public func hasFullRemindersAccess() -> Bool {
        EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    public func requestAccess() async -> Bool {
        if hasFullRemindersAccess() { return true }
        do {
            return try await eventStore.requestFullAccessToReminders()
        } catch {
            return false
        }
    }

    public func fetchReminderLists() -> [AppleReminderListInfo] {
        guard hasFullRemindersAccess() else { return [] }
        return eventStore.calendars(for: .reminder)
            .map { AppleReminderListInfo(id: $0.calendarIdentifier, title: $0.title) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func fetchPendingCandidates(config: AppleRemindersConfigEnvelope) async -> [AppleReminderCandidate] {
        guard config.isEnabled, hasFullRemindersAccess() else { return [] }

        let targetCalendars: [EKCalendar]
        if config.selectedListId == "@default" {
            if let defCal = eventStore.defaultCalendarForNewReminders() {
                targetCalendars = [defCal]
            } else {
                targetCalendars = eventStore.calendars(for: .reminder)
            }
        } else {
            let matched = eventStore.calendars(for: .reminder).filter { $0.calendarIdentifier == config.selectedListId }
            targetCalendars = matched.isEmpty
                ? (eventStore.defaultCalendarForNewReminders().map { [$0] } ?? [])
                : matched
        }

        guard !targetCalendars.isEmpty else { return [] }
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: targetCalendars
        )

        let rawReminders: [EKReminder] = await withCheckedContinuation { cont in
            eventStore.fetchReminders(matching: predicate) { items in
                cont.resume(returning: items ?? [])
            }
        }

        let excluded = Set(config.importedReminderIds).union(config.dismissedReminderIds)
        let cal = Calendar.current
        var out: [AppleReminderCandidate] = []
        for rem in rawReminders {
            guard !rem.isCompleted else { continue }
            let id = rem.calendarItemIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !excluded.contains(id) else { continue }
            let title = (rem.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = (rem.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let urlStr = rem.url?.absoluteString ?? ""
            if title.isEmpty && notes.isEmpty && urlStr.isEmpty { continue }

            var dueMillis: Int64? = nil
            if let comps = rem.dueDateComponents,
               let year = comps.year, let month = comps.month, let day = comps.day,
               let localDate = cal.date(from: DateComponents(year: year, month: month, day: day)) {
                dueMillis = DateEpochConverter.startOfDayMillis(for: localDate, calendar: cal)
            }

            out.append(
                AppleReminderCandidate(
                    id: id,
                    listId: rem.calendar?.calendarIdentifier ?? config.selectedListId,
                    listTitle: rem.calendar?.title ?? config.selectedListTitle,
                    title: title.isEmpty ? "Reminder" : title,
                    notes: notes,
                    urlString: urlStr,
                    dueEpochMillis: dueMillis
                )
            )
        }
        return out
    }

    public func applyPostImportAction(
        candidate: AppleReminderCandidate,
        config: AppleRemindersConfigEnvelope
    ) {
        guard hasFullRemindersAccess() else { return }
        guard let item = eventStore.calendarItem(withIdentifier: candidate.id) as? EKReminder else {
            return
        }
        switch config.postImportAction {
        case .keepOpen:
            return
        case .complete:
            item.isCompleted = true
            item.completionDate = Date()
            try? eventStore.save(item, commit: true)
        case .delete:
            try? eventStore.remove(item, commit: true)
        }
    }

    // Deterministic static filter/mapper for unit tests
    public static func filterAndNormalizeCandidates(
        _ raw: [AppleReminderCandidate],
        excludedIds: Set<String>
    ) -> [AppleReminderCandidate] {
        raw.compactMap { item in
            let id = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !excludedIds.contains(id) else { return nil }
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = item.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty && notes.isEmpty && url.isEmpty { return nil }
            var copy = item
            copy.id = id
            copy.title = title.isEmpty ? "Reminder" : title
            copy.notes = notes
            copy.urlString = url
            return copy
        }
    }
}
