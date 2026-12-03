import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit
import ThingsbookCore

public struct SharedAttachmentPayload: Sendable {
    public let fileName: String
    public let mimeType: String
    public let data: Data
}

@MainActor
final class ShareExtensionModel: ObservableObject {
    @Published var title: String = ""
    @Published var notes: String = ""
    @Published var targetSchedule: ScheduleState = .inbox
    @Published var attachedFiles: [SharedAttachmentPayload] = []
    @Published var isLoadingItems: Bool = true
    @Published var isSaving: Bool = false

    let lang: AppLanguage = {
        let bridge = ThingsSQLiteDatabase.loadWidgetStateBridge()
        return AppLanguage(rawValue: bridge.languageCode) ?? .system
    }()

    func tr(_ key: String) -> String {
        ThingsStrings.shared.text(key, lang: lang)
    }

    func trf(_ key: String, _ args: CVarArg...) -> String {
        let fmt = ThingsStrings.shared.text(key, lang: lang)
        let normalized = fmt.replacingOccurrences(
            of: #"%(\d+)\$s"#,
            with: "%$1$@",
            options: .regularExpression
        ).replacingOccurrences(of: "%s", with: "%@")
        return String(format: normalized, locale: lang.locale, arguments: args)
    }
}

struct ShareExtensionCardView: View {
    @ObservedObject var model: ShareExtensionModel
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 0.16, green: 0.49, blue: 0.96))

                Text(model.tr("v39_share_ext_title"))
                    .font(.system(size: 14, weight: .bold))

                Spacer()

                if !model.attachedFiles.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(model.trf("v39_share_ext_files_attached", model.attachedFiles.count))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
            }

            TextField(model.tr("placeholder_todo_title"), text: $model.title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, weight: .medium))

            TextEditor(text: $model.notes)
                .font(.system(size: 12))
                .frame(minHeight: 84, maxHeight: 120)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
                )

            HStack(spacing: 10) {
                Picker("", selection: $model.targetSchedule) {
                    Text(model.tr("view_inbox")).tag(ScheduleState.inbox)
                    Text(model.tr("view_today")).tag(ScheduleState.today)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 176)

                Spacer()

                Button(model.tr("action_cancel")) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(model.tr("v39_share_ext_save_btn")) {
                    onSave()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isSaving || (model.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.attachedFiles.isEmpty))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 408)
    }
}

@objc(ThingsbookShareViewController)
public final class ThingsbookShareViewController: NSViewController {
    private let model = ShareExtensionModel()

    public override func loadView() {
        let root = ShareExtensionCardView(
            model: model,
            onCancel: { [weak self] in self?.cancelShare() },
            onSave: { [weak self] in self?.commitShare() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: 408, height: 268)
        self.view = hosting
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        Task { @MainActor in
            await extractSharedItems()
        }
    }

    @MainActor
    private func extractSharedItems() async {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            model.isLoadingItems = false
            return
        }

        var candidateTitle = ""
        var textBlocks: [String] = []
        var webLinks: [String] = []
        var files: [SharedAttachmentPayload] = []

        for item in items {
            if let attrTitle = item.attributedTitle?.string.trimmingCharacters(in: .whitespacesAndNewlines),
               !attrTitle.isEmpty, candidateTitle.isEmpty {
                candidateTitle = attrTitle
            }
            if let content = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines),
               !content.isEmpty {
                textBlocks.append(content)
            }

            for provider in (item.attachments ?? []) {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = await Self.loadURL(from: provider, typeIdentifier: UTType.fileURL.identifier) {
                        if let payload = Self.readAttachmentFile(url: url) {
                            files.append(payload)
                            if candidateTitle.isEmpty {
                                candidateTitle = url.deletingPathExtension().lastPathComponent
                            }
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await Self.loadURL(from: provider, typeIdentifier: UTType.url.identifier) {
                        if url.isFileURL {
                            if let payload = Self.readAttachmentFile(url: url) {
                                files.append(payload)
                            }
                        } else {
                            webLinks.append(url.absoluteString)
                            if candidateTitle.isEmpty {
                                candidateTitle = url.host ?? url.absoluteString
                            }
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                    if let data = await Self.loadData(from: provider, typeIdentifier: UTType.pdf.identifier),
                       data.count <= 5 * 1024 * 1024 {
                        files.append(SharedAttachmentPayload(fileName: "SharedDocument.pdf", mimeType: "application/pdf", data: data))
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let data = await Self.loadData(from: provider, typeIdentifier: UTType.image.identifier),
                       data.count <= 5 * 1024 * 1024 {
                        files.append(SharedAttachmentPayload(fileName: "SharedImage.png", mimeType: "image/png", data: data))
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let str = await Self.loadText(from: provider) {
                        let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty, !textBlocks.contains(clean) {
                            textBlocks.append(clean)
                        }
                    }
                }
            }
        }

        if candidateTitle.isEmpty, let firstBlock = textBlocks.first {
            let lines = firstBlock.components(separatedBy: .newlines)
            candidateTitle = String((lines.first ?? firstBlock).prefix(180))
            let remainder = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            textBlocks = remainder.isEmpty ? [] : [remainder]
        }

        var noteSections: [String] = textBlocks
        for link in webLinks {
            let label = candidateTitle.isEmpty ? link : candidateTitle
            noteSections.append("[🔗 \(label)](\(link))")
        }

        model.title = candidateTitle
        model.notes = noteSections.joined(separator: "\n\n")
        model.attachedFiles = files
        model.isLoadingItems = false
    }

    private static func loadURL(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    cont.resume(returning: url)
                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    cont.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    cont.resume(returning: url)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private static func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let str = item as? String {
                    cont.resume(returning: str)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    cont.resume(returning: str)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private static func loadData(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { cont in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                cont.resume(returning: data)
            }
        }
    }

    private static func readAttachmentFile(url: URL) -> SharedAttachmentPayload? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 5 * 1024 * 1024 else {
            return nil
        }
        let ext = url.pathExtension.lowercased()
        let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        let name = url.lastPathComponent.isEmpty ? "attachment" : url.lastPathComponent
        return SharedAttachmentPayload(fileName: name, mimeType: mime, data: data)
    }

    @MainActor
    private func cancelShare() {
        let err = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        extensionContext?.cancelRequest(withError: err)
    }

    @MainActor
    private func commitShare() {
        guard !model.isSaving else { return }
        model.isSaving = true

        let finalTitle = model.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalNotes = model.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = finalTitle.isEmpty
            ? (model.attachedFiles.first?.fileName ?? "Shared Item")
            : finalTitle
        let schedule = model.targetSchedule
        let whenDate: Int64? = (schedule == .today) ? DateEpochConverter.startOfDayMillis(for: Date()) : nil

        do {
            let db = try ThingsSQLiteDatabase()
            let created = try db.createTask(
                title: resolvedTitle,
                notes: finalNotes,
                scheduleState: schedule,
                whenDate: whenDate
            )
            for file in model.attachedFiles {
                _ = try? db.addAttachment(
                    taskId: created.id,
                    fileName: file.fileName,
                    mimeType: file.mimeType,
                    data: file.data
                )
            }
            ThingsSQLiteDatabase.notifyExternalDatabaseMutated()
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // Fall through and complete cleanly
        }

        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
