import SwiftUI
import AppKit
import Quartz
import ThingsbookCore

// MARK: - Group 5: Native macOS Quick Look Panel Coordinator (QLPreviewPanel)

@MainActor
public final class MacQuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = MacQuickLookCoordinator()

    private var previewURLs: [URL] = []

    private override init() {
        super.init()
    }

    @discardableResult
    public func toggleQuickLook(
        attachments: [TaskAttachment],
        database: ThingsSQLiteDatabase
    ) -> Bool {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return true
        }
        guard let first = attachments.first else { return false }
        return presentQuickLook(attachments: attachments, initialAttachment: first, database: database)
    }

    @discardableResult
    public func presentQuickLook(
        attachments: [TaskAttachment],
        initialAttachment: TaskAttachment,
        database: ThingsSQLiteDatabase
    ) -> Bool {
        var resolved: [(id: String, url: URL)] = []
        for att in attachments {
            if let url = database.resolveAttachmentURL(att),
               FileManager.default.fileExists(atPath: url.path) {
                resolved.append((att.id, url))
            }
        }
        if resolved.isEmpty,
           let singleURL = database.resolveAttachmentURL(initialAttachment),
           FileManager.default.fileExists(atPath: singleURL.path) {
            resolved.append((initialAttachment.id, singleURL))
        }
        guard !resolved.isEmpty, let panel = QLPreviewPanel.shared() else {
            return false
        }

        previewURLs = resolved.map(\.url)
        let targetIndex = resolved.firstIndex(where: { $0.id == initialAttachment.id }) ?? 0

        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = targetIndex
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    nonisolated public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            previewURLs.count
        }
    }

    nonisolated public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard previewURLs.indices.contains(index) else { return nil }
            return previewURLs[index] as NSURL
        }
    }
}

// MARK: - Group 5: Native macOS System Share Button (NSSharingServicePicker)

public struct MacShareMenuButton: View {
    public let tint: Color
    public let size: CGFloat
    public let cornerRadius: CGFloat
    public let helpText: String
    public let makeShareItems: () -> [Any]

    @State private var isHovering = false
    @State private var triggerCount = 0

    public init(
        tint: Color = .secondary,
        size: CGFloat = 26,
        cornerRadius: CGFloat = 6.5,
        helpText: String,
        makeShareItems: @escaping () -> [Any]
    ) {
        self.tint = tint
        self.size = size
        self.cornerRadius = cornerRadius
        self.helpText = helpText
        self.makeShareItems = makeShareItems
    }

    public var body: some View {
        Button {
            triggerCount += 1
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isHovering ? ThingsMacPalette.accentBlue : tint)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isHovering ? ThingsMacPalette.accentBlue.opacity(0.11) : Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            isHovering ? ThingsMacPalette.accentBlue.opacity(0.28) : Color.primary.opacity(0.07),
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
        .background(
            MacSharePickerAnchorRepresentable(
                triggerCount: triggerCount,
                makeShareItems: makeShareItems
            )
        )
        .thingsTooltip(helpText)
        .accessibilityLabel(helpText)
    }
}

private struct MacSharePickerAnchorRepresentable: NSViewRepresentable {
    let triggerCount: Int
    let makeShareItems: () -> [Any]

    final class Coordinator {
        var lastTriggerCount: Int = 0
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let v = MacPassthroughAnchorNSView()
        context.coordinator.lastTriggerCount = triggerCount
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard triggerCount != context.coordinator.lastTriggerCount else { return }
        context.coordinator.lastTriggerCount = triggerCount
        let items = makeShareItems()
        guard !items.isEmpty, nsView.window != nil else { return }
        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: nsView.bounds, of: nsView, preferredEdge: .minY)
    }
}

private final class MacPassthroughAnchorNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

// MARK: - Group 5: Native macOS Print & Clean PDF Checklist Exporter (⌘P)

@MainActor
public enum MacPrintChecklistService {
    public static func printCurrentDestination(store: ThingsbookStore) {
        store.flushModalDraftsIfNeeded()
        let attributed = buildPrintableDocument(store: store)

        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.topMargin = 44
        printInfo.bottomMargin = 44
        printInfo.leftMargin = 46
        printInfo.rightMargin = 46
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic

        let printableWidth = max(320, printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: 640))
        textView.appearance = NSAppearance(named: .aqua)
        textView.drawsBackground = true
        textView.backgroundColor = .white
        textView.isEditable = false
        textView.isSelectable = false
        textView.textContainerInset = .zero
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: printableWidth, height: CGFloat.greatestFiniteMagnitude)
        textView.textStorage?.setAttributedString(attributed)
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)

        if let lm = textView.layoutManager, let tc = textView.textContainer {
            let used = lm.usedRect(for: tc)
            textView.frame = NSRect(x: 0, y: 0, width: printableWidth, height: max(200, ceil(used.height) + 24))
        }

        let op = NSPrintOperation(view: textView, printInfo: printInfo)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.jobTitle = documentTitle(for: store)

        if let keyWin = NSApp.keyWindow {
            op.runModal(for: keyWin, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    public static func buildPrintableDocument(store: ThingsbookStore) -> NSAttributedString {
        let doc = NSMutableAttributedString()
        let titleText = documentTitle(for: store)

        let df = DateFormatter()
        df.locale = store.preferences.language.locale
        df.dateStyle = .full
        df.timeStyle = .none
        let dateStamp = df.string(from: Date())

        appendHeading1(titleText, to: doc)
        appendSubtitle("Thingsbook · \(dateStamp)", to: doc)

        switch store.selectedDestination {
        case .smartView(let sv):
            switch sv {
            case .inbox:
                appendTaskList(store.filterTasksByActiveTag(store.inboxTasks), store: store, showContext: true, to: doc)
            case .today:
                let daytime = store.filterTasksByActiveTag(store.todayDaytimeTasks)
                let evening = store.filterTasksByActiveTag(store.thisEveningTasks)
                if !daytime.isEmpty {
                    appendTaskList(daytime, store: store, showContext: true, to: doc)
                }
                if !evening.isEmpty {
                    appendHeading2(store.tr("view_this_evening"), to: doc)
                    appendTaskList(evening, store: store, showContext: true, to: doc)
                }
                if daytime.isEmpty && evening.isEmpty {
                    appendEmptyNote(store.tr("empty_today"), to: doc)
                }
            case .upcoming:
                let upcoming = store.filterTasksByActiveTag(store.upcomingTasks)
                if upcoming.isEmpty {
                    appendEmptyNote(store.tr("empty_view"), to: doc)
                } else {
                    let todayEpoch = DateEpochConverter.epochDay(for: Date())
                    let grouped = Dictionary(grouping: upcoming) { task -> Int in
                        guard let w = task.whenDate ?? (task.isMilestone ? task.deadline : nil) else { return Int.max }
                        return max(todayEpoch + 1, DateEpochConverter.epochDay(forMillis: w))
                    }
                    let dayFormatter = DateFormatter()
                    dayFormatter.locale = store.preferences.language.locale
                    dayFormatter.dateStyle = .full
                    for day in grouped.keys.sorted() {
                        let tasks = TaskViewSorter.sort(grouped[day] ?? [], mode: store.preferences.viewSortMode)
                        if day < Int.max {
                            let d = DateEpochConverter.date(fromEpochDay: day)
                            appendHeading2(dayFormatter.string(from: d), to: doc)
                        }
                        appendTaskList(tasks, store: store, showContext: true, to: doc)
                    }
                }
            case .anytime:
                appendTaskList(store.filterTasksByActiveTag(store.anytimeTasks), store: store, showContext: true, to: doc)
            case .someday:
                appendTaskList(store.filterTasksByActiveTag(store.somedayTasks), store: store, showContext: true, to: doc)
            case .logbook:
                appendTaskList(Array(store.filterTasksByActiveTag(store.logbookTasks).prefix(100)), store: store, showContext: true, to: doc)
            case .trash:
                appendTaskList(store.trashedTasks, store: store, showContext: true, to: doc)
            }

        case .project(let pid):
            if let project = store.project(byId: pid) {
                let cleanNotes = project.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanNotes.isEmpty {
                    appendParagraph(cleanNotes, color: .darkGray, fontSize: 10.5, bottomSpacing: 12, to: doc)
                }
                let open = store.tasksForProject(pid)
                let headings = (store.headingsByProject[pid] ?? []).filter { !$0.isDeleted && !$0.isArchived }
                let validHeadingIds = Set(headings.map(\.id))
                let unheaded = TaskViewSorter.sort(
                    open.filter { t in
                        guard let hid = t.headingId else { return true }
                        return !validHeadingIds.contains(hid)
                    },
                    mode: store.preferences.viewSortMode
                )
                if !unheaded.isEmpty {
                    appendTaskList(unheaded, store: store, showContext: false, to: doc)
                }
                for heading in headings {
                    let sec = TaskViewSorter.sort(open.filter { $0.headingId == heading.id }, mode: store.preferences.viewSortMode)
                    if !sec.isEmpty || !heading.title.isEmpty {
                        appendHeading2(heading.title, to: doc)
                        appendTaskList(sec, store: store, showContext: false, to: doc)
                    }
                }
            }

        case .area(let aid):
            let areaProjects = store.projectsForArea(aid)
            for proj in areaProjects {
                appendHeading2(proj.title, to: doc)
                let pTasks = store.tasksForProject(proj.id)
                appendTaskList(pTasks, store: store, showContext: false, to: doc)
            }
            let loose = store.looseTasksForArea(aid)
            if !loose.isEmpty {
                if !areaProjects.isEmpty {
                    appendHeading2(store.tr("entity_todos"), to: doc)
                }
                appendTaskList(loose, store: store, showContext: false, to: doc)
            }

        case .perspective(let pid):
            if let p = store.perspective(byId: pid) {
                appendTaskList(store.tasksForPerspective(p), store: store, showContext: true, to: doc)
            }
        }

        return doc
    }

    private static func documentTitle(for store: ThingsbookStore) -> String {
        switch store.selectedDestination {
        case .smartView(let sv):
            return store.tr(sv.titleKey)
        case .project(let pid):
            return store.project(byId: pid)?.title ?? store.tr("entity_project")
        case .area(let aid):
            return store.area(byId: aid)?.title ?? store.tr("entity_area")
        case .perspective(let pid):
            return store.perspective(byId: pid)?.title ?? "Perspective"
        }
    }

    private static func appendHeading1(_ text: String, to doc: NSMutableAttributedString) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 3
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 21, weight: .bold),
            .foregroundColor: NSColor.black,
            .paragraphStyle: style
        ]
        doc.append(NSAttributedString(string: "\(text)\n", attributes: attrs))
    }

    private static func appendSubtitle(_ text: String, to doc: NSMutableAttributedString) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 14
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.darkGray,
            .paragraphStyle: style
        ]
        doc.append(NSAttributedString(string: "\(text)\n", attributes: attrs))
    }

    private static func appendHeading2(_ text: String, to doc: NSMutableAttributedString) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 11
        style.paragraphSpacing = 5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
            .foregroundColor: NSColor.black,
            .paragraphStyle: style
        ]
        doc.append(NSAttributedString(string: "\(text)\n", attributes: attrs))
    }

    private static func appendEmptyNote(_ text: String, to doc: NSMutableAttributedString) {
        appendParagraph(text, color: .gray, fontSize: 11, bottomSpacing: 8, to: doc)
    }

    private static func appendParagraph(
        _ text: String,
        color: NSColor,
        fontSize: CGFloat,
        bottomSpacing: CGFloat,
        leftIndent: CGFloat = 0,
        to doc: NSMutableAttributedString
    ) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = bottomSpacing
        style.firstLineHeadIndent = leftIndent
        style.headIndent = leftIndent
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        doc.append(NSAttributedString(string: "\(text)\n", attributes: attrs))
    }

    private static func appendTaskList(
        _ tasks: [TaskItem],
        store: ThingsbookStore,
        showContext: Bool,
        to doc: NSMutableAttributedString
    ) {
        guard !tasks.isEmpty else { return }
        let untitled = store.tr("macos_untitled_todo")

        for task in tasks {
            let box: String
            switch task.status {
            case .completed: box = "☑"
            case .canceled: box = "☒"
            case .open: box = task.isMilestone ? "◇" : (task.isInProgress ? "◐" : "☐")
            }

            let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? untitled : task.title
            var metaParts: [String] = []
            if showContext {
                if let pid = task.projectId, let proj = store.project(byId: pid) {
                    metaParts.append(proj.title)
                } else if let aid = task.areaId, let area = store.area(byId: aid) {
                    metaParts.append(area.title)
                }
            }
            if let tb = task.formattedTimeblockPill ?? task.formattedStandaloneDurationPill {
                metaParts.append(tb)
            }
            if !task.tags.isEmpty {
                metaParts.append(task.tags.map { "#\($0.title)" }.joined(separator: " "))
            }

            let rowStyle = NSMutableParagraphStyle()
            rowStyle.headIndent = 18
            rowStyle.paragraphSpacing = (task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && task.checklistItems.isEmpty) ? 5.5 : 2.0

            let line = NSMutableAttributedString(
                string: "\(box)  \(title)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: task.status == .open ? NSColor.black : NSColor.darkGray,
                    .paragraphStyle: rowStyle
                ]
            )
            if !metaParts.isEmpty {
                line.append(
                    NSAttributedString(
                        string: "   (\(metaParts.joined(separator: " · ")))",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
                            .foregroundColor: NSColor.darkGray,
                            .paragraphStyle: rowStyle
                        ]
                    )
                )
            }
            line.append(NSAttributedString(string: "\n"))
            doc.append(line)

            let cleanNotes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanNotes.isEmpty {
                appendParagraph(
                    String(cleanNotes.prefix(400)),
                    color: .darkGray,
                    fontSize: 9.8,
                    bottomSpacing: task.checklistItems.isEmpty ? 5.5 : 2.5,
                    leftIndent: 20,
                    to: doc
                )
            }

            let checklist = task.checklistItems.filter { !$0.isDeleted }
            for (idx, sub) in checklist.enumerated() {
                let subBox = sub.isCompleted ? "☑" : "☐"
                appendParagraph(
                    "\(subBox) \(sub.title)",
                    color: sub.isCompleted ? .gray : .darkGray,
                    fontSize: 9.8,
                    bottomSpacing: idx == checklist.count - 1 ? 6.0 : 1.5,
                    leftIndent: 22,
                    to: doc
                )
            }
        }
    }
}
