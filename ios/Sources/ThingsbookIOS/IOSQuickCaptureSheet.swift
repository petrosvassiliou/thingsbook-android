import AVFoundation
import Speech
import SwiftUI
import ThingsbookCore

struct IOSQuickCaptureSheet: View {
    @ObservedObject var store: ThingsbookStore
    let initialDestination: NavigationDestination
    var prefillTitle: String = ""
    var prefillNotes: String = ""
    var autoStartVoice: Bool = false

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTitleFocused: Bool

    @State private var rawTitle = ""
    @State private var notes = ""
    @State private var targetSchedule: ScheduleState = .inbox
    @State private var selectedProjectId: String = ""
    @State private var isSmartParsing = false
    @StateObject private var speechController = IOSSpeechDictationController()

    var body: some View {
        let parsed = store.parseSmartSyntax(rawTitle)

        NavigationStack {
            Form {
                Section {
                    TextField(store.tr("v39_menubar_quick_add_placeholder"), text: $rawTitle, axis: .vertical)
                        .font(.system(size: 18, weight: .semibold))
                        .focused($isTitleFocused)

                    TextField(store.tr("entity_todo"), text: $notes, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(2...6)

                    if !parsed.matchedTags.isEmpty || parsed.whenDate != nil || parsed.deadline != nil {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if parsed.whenDate != nil {
                                    Label(store.tr("action_when"), systemImage: "calendar")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(IOSPalette.todayStar.opacity(0.16)))
                                        .foregroundStyle(IOSPalette.todayStar)
                                }
                                if parsed.deadline != nil {
                                    Label(store.tr("action_deadline"), systemImage: "flag.fill")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(IOSPalette.deadlineRed.opacity(0.16)))
                                        .foregroundStyle(IOSPalette.deadlineRed)
                                }
                                ForEach(parsed.matchedTags) { tag in
                                    Text("#\(tag.title)")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(IOSPalette.accentBlue.opacity(0.14)))
                                        .foregroundStyle(IOSPalette.accentBlue)
                                }
                            }
                        }
                    }
                }

                Section {
                    Picker(store.tr("action_when"), selection: $targetSchedule) {
                        Text(store.tr("view_inbox")).tag(ScheduleState.inbox)
                        Text(store.tr("view_today")).tag(ScheduleState.today)
                        Text(store.tr("view_this_evening")).tag(ScheduleState.thisEvening)
                        Text(store.tr("view_anytime")).tag(ScheduleState.anytime)
                        Text(store.tr("view_someday")).tag(ScheduleState.someday)
                    }

                    if !store.projects.isEmpty {
                        Picker(store.tr("entity_project"), selection: $selectedProjectId) {
                            Text("—").tag("")
                            ForEach(store.projects) { proj in
                                Text(proj.title).tag(proj.id)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        if speechController.isRecording {
                            speechController.stop()
                        } else {
                            speechController.start(locale: store.preferences.language.locale) { transcript in
                                rawTitle = transcript
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: speechController.isRecording ? "stop.circle.fill" : "mic.fill")
                                .foregroundStyle(speechController.isRecording ? .red : IOSPalette.accentBlue)
                            Text(speechController.isRecording ? store.tr("macos_voice_listening") : store.tr("voice_capture_btn"))
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }

                    if !rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            isSmartParsing = true
                            let dump = [rawTitle, notes]
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                                .joined(separator: "\n")
                            let dest: QuickShareDestination = selectedProjectId.isEmpty
                                ? (targetSchedule == .today ? .today : .inbox)
                                : .project(selectedProjectId)
                            Task {
                                _ = await store.smartParseVoiceDump(
                                    rawText: dump,
                                    defaultDestination: dest
                                )
                                await MainActor.run {
                                    isSmartParsing = false
                                    dismiss()
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if isSmartParsing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "sparkles")
                                }
                                Text(store.tr("voice_smart_parse_gemini"))
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(IOSPalette.accentBlue)
                        }
                        .disabled(isSmartParsing)
                    }

                    if let err = speechController.errorMessage {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(store.tr("entity_new_todo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_cancel")) {
                        speechController.stop()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("macos_action_add")) {
                        speechController.stop()
                        saveQuickCapture()
                    }
                    .fontWeight(.bold)
                    .disabled(rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                rawTitle = prefillTitle
                notes = prefillNotes
                switch initialDestination {
                case .smartView(.today):
                    targetSchedule = .today
                case .smartView(.anytime):
                    targetSchedule = .anytime
                case .smartView(.someday):
                    targetSchedule = .someday
                case .project(let pid):
                    selectedProjectId = pid
                    targetSchedule = .anytime
                default:
                    targetSchedule = .inbox
                }
                if autoStartVoice {
                    speechController.start(locale: store.preferences.language.locale) { transcript in
                        rawTitle = transcript
                    }
                } else {
                    isTitleFocused = true
                }
            }
            .onDisappear {
                speechController.stop()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func saveQuickCapture() {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        IOSHaptics.taskCompleted()

        let dest: QuickShareDestination
        if !selectedProjectId.isEmpty {
            dest = .project(selectedProjectId)
        } else if case .area(let aid) = initialDestination {
            dest = .area(aid)
        } else {
            switch targetSchedule {
            case .today: dest = .today
            case .thisEvening: dest = .thisEvening
            case .anytime: dest = .anytime
            case .someday: dest = .someday
            default: dest = .inbox
            }
        }

        let parsed = store.parseSmartSyntax(trimmed)
        let titleToSave = parsed.cleanTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? trimmed
            : parsed.cleanTitle
        store.quickCaptureTask(
            title: titleToSave,
            notes: notes,
            destination: dest,
            scheduleStateOverride: parsed.scheduleState,
            whenDate: parsed.whenDate,
            deadline: parsed.deadline,
            durationMinutes: parsed.durationMinutes,
            tagIds: parsed.matchedTagIds,
            isMilestone: parsed.isMilestone,
            isInProgress: parsed.isInProgress
        )
        dismiss()
    }
}

@MainActor
final class IOSSpeechDictationController: ObservableObject {
    @Published var isRecording = false
    @Published var errorMessage: String?

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    func start(locale: Locale, onTranscript: @escaping (String) -> Void) {
        errorMessage = nil
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else {
                    self.errorMessage = "Microphone / Speech permission required."
                    return
                }
                let audioSession = AVAudioSession.sharedInstance()
                do {
                    try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
                    try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
                } catch {
                    self.errorMessage = error.localizedDescription
                    return
                }

                guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
                      recognizer.isAvailable else {
                    self.errorMessage = "Speech recognition unavailable."
                    return
                }

                let req = SFSpeechAudioBufferRecognitionRequest()
                req.shouldReportPartialResults = true
                self.recognitionRequest = req

                let inputNode = self.audioEngine.inputNode
                let format = inputNode.outputFormat(forBus: 0)
                inputNode.removeTap(onBus: 0)
                inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                    req.append(buffer)
                }

                self.audioEngine.prepare()
                do {
                    try self.audioEngine.start()
                    self.isRecording = true
                } catch {
                    self.errorMessage = error.localizedDescription
                    return
                }

                self.recognitionTask = recognizer.recognitionTask(with: req) { result, err in
                    Task { @MainActor in
                        if let result {
                            onTranscript(result.bestTranscription.formattedString)
                        }
                        if err != nil || (result?.isFinal == true) {
                            self.stop()
                        }
                    }
                }
            }
        }
    }

    func stop() {
        guard isRecording || recognitionRequest != nil else { return }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
