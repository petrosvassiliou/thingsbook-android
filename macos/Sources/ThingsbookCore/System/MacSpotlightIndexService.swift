import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

public enum MacSpotlightIdentifierTarget: Equatable, Sendable {
    case task(String)
    case project(String)
}

public final class MacSpotlightIndexService: @unchecked Sendable {
    public static let shared = MacSpotlightIndexService()
    public static let domainIdentifier = "com.thingsbook.macos.items"
    public static let taskPrefix = "thingsbook:task:"
    public static let projectPrefix = "thingsbook:project:"

    private let indexQueue = DispatchQueue(label: "com.thingsbook.macos.spotlight", qos: .utility)
    private var pendingWorkItem: DispatchWorkItem?
    private let stateLock = NSLock()
    private var lastIndexedDigest: Int = 0

    private init() {}

    public static func parseIdentifier(_ rawIdentifier: String?) -> MacSpotlightIdentifierTarget? {
        guard let raw = rawIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix(taskPrefix) {
            let id = String(raw.dropFirst(taskPrefix.count))
            return id.isEmpty ? nil : .task(id)
        }
        if raw.hasPrefix(projectPrefix) {
            let id = String(raw.dropFirst(projectPrefix.count))
            return id.isEmpty ? nil : .project(id)
        }
        return nil
    }

    public static func taskIdentifier(for taskId: String) -> String {
        "\(taskPrefix)\(taskId)"
    }

    public static func projectIdentifier(for projectId: String) -> String {
        "\(projectPrefix)\(projectId)"
    }

    public func clearAllIndexedItems() {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        stateLock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        lastIndexedDigest = 0
        stateLock.unlock()

        CSSearchableIndex.default().deleteSearchableItems(
            withDomainIdentifiers: [Self.domainIdentifier],
            completionHandler: nil
        )
    }

    public func syncIndexDebounced(
        openTasks: [TaskItem],
        activeProjects: [Project],
        areas: [Area],
        isPrivacyLocked: Bool,
        untitledTodoLabel: String
    ) {
        if isPrivacyLocked {
            clearAllIndexedItems()
            return
        }
        guard CSSearchableIndex.isIndexingAvailable() else { return }

        stateLock.lock()
        pendingWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.performSyncIndex(
                openTasks: openTasks,
                activeProjects: activeProjects,
                areas: areas,
                untitledTodoLabel: untitledTodoLabel
            )
        }
        pendingWorkItem = work
        stateLock.unlock()

        indexQueue.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    private func performSyncIndex(
        openTasks: [TaskItem],
        activeProjects: [Project],
        areas: [Area],
        untitledTodoLabel: String
    ) {
        var hasher = Hasher()
        for p in activeProjects {
            hasher.combine(p.id)
            hasher.combine(p.updatedAt)
            hasher.combine(p.title)
        }
        for t in openTasks {
            hasher.combine(t.id)
            hasher.combine(t.updatedAt)
            hasher.combine(t.title)
            hasher.combine(t.scheduleState)
        }
        let digest = hasher.finalize()

        stateLock.lock()
        if digest == lastIndexedDigest {
            stateLock.unlock()
            return
        }
        lastIndexedDigest = digest
        stateLock.unlock()

        let areaById = Dictionary(areas.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let projectById = Dictionary(activeProjects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var searchableItems: [CSSearchableItem] = []
        searchableItems.reserveCapacity(activeProjects.count + openTasks.count)

        for proj in activeProjects where proj.status == .active && !proj.isDeleted {
            let attrs = CSSearchableItemAttributeSet(contentType: .folder)
            attrs.title = proj.title
            var descParts: [String] = []
            if let aid = proj.areaId, let area = areaById[aid] {
                descParts.append(area.title)
            }
            let cleanNotes = proj.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanNotes.isEmpty {
                descParts.append(String(cleanNotes.prefix(240)))
            }
            attrs.contentDescription = descParts.joined(separator: " · ")
            searchableItems.append(
                CSSearchableItem(
                    uniqueIdentifier: Self.projectIdentifier(for: proj.id),
                    domainIdentifier: Self.domainIdentifier,
                    attributeSet: attrs
                )
            )
        }

        for task in openTasks where task.status == .open && !task.isDeleted {
            let attrs = CSSearchableItemAttributeSet(contentType: .item)
            let cleanTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            attrs.title = cleanTitle.isEmpty ? untitledTodoLabel : cleanTitle

            var contextParts: [String] = []
            if let pid = task.projectId, let proj = projectById[pid] {
                if let aid = proj.areaId, let area = areaById[aid] {
                    contextParts.append("\(area.title) › \(proj.title)")
                } else {
                    contextParts.append(proj.title)
                }
            } else if let aid = task.areaId, let area = areaById[aid] {
                contextParts.append(area.title)
            }
            let cleanNotes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanNotes.isEmpty {
                contextParts.append(String(cleanNotes.prefix(240)))
            }
            attrs.contentDescription = contextParts.joined(separator: " — ")

            var keywords = task.tags.map(\.title)
            keywords.append(task.scheduleState.rawValue.lowercased())
            if let pid = task.projectId, let proj = projectById[pid] {
                keywords.append(proj.title)
            }
            attrs.keywords = keywords

            searchableItems.append(
                CSSearchableItem(
                    uniqueIdentifier: Self.taskIdentifier(for: task.id),
                    domainIdentifier: Self.domainIdentifier,
                    attributeSet: attrs
                )
            )
        }

        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [Self.domainIdentifier]) { _ in
            guard !searchableItems.isEmpty else { return }
            index.indexSearchableItems(searchableItems, completionHandler: nil)
        }
    }
}
