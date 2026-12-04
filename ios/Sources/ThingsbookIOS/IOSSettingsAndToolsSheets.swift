import SwiftUI
import ThingsbookCore
import UIKit
import UniformTypeIdentifiers

// MARK: - Complete iOS Settings Sheet

struct IOSSettingsSheetView: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.dismiss) private var dismiss

    @State private var emailInput = ""
    @State private var passwordInput = ""
    @State private var mergeLocalOnLogin = true
    @State private var isAuthBusy = false
    @State private var authMessage: String?

    @State private var geminiApiKey = ""
    @State private var backupPassword = ""
    @State private var exportedDoc: IOSExportBinaryDocument?
    @State private var exportedFileName = "Thingsbook-Backup.tbbackup"
    @State private var isFileExporterOpen = false
    @State private var isBackupImporterOpen = false
    @State private var isCsvImporterOpen = false
    @State private var isCheckingUpdates = false
    @State private var updateStatusNote: String?

    var body: some View {
        NavigationStack {
            Form {
                // 1. Appearance, Language & Behavior
                Section(store.tr("settings_title")) {
                    Picker(store.tr("settings_language"), selection: $store.preferences.language) {
                        ForEach(AppLanguage.orderedMenuCases) { lang in
                            Text("\(lang.flagEmoji) \(lang.rawValue.uppercased())").tag(lang)
                        }
                    }

                    Picker("Theme", selection: $store.preferences.themeMode) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }

                    Toggle(store.tr("settings_group_today_title"), isOn: $store.preferences.groupTodayByProjectOrArea)

                    Toggle(
                        store.tr("v30_settings_show_perspectives"),
                        isOn: Binding(
                            get: { store.showPerspectivesInSidebar },
                            set: { store.setShowPerspectivesInSidebar($0) }
                        )
                    )

                    Picker(store.tr("v391_when_deadline_mode_title"), selection: $store.preferences.whenEndDateMode) {
                        Text(store.tr("v391_when_deadline_clamp")).tag(WhenEndDateMode.clamp.rawValue)
                        Text(store.tr("v391_when_deadline_preserve_span")).tag(WhenEndDateMode.preserveSpan.rawValue)
                    }
                }

                // 2. Workday Capacity & Security
                Section(store.tr("v31_settings_workday_hours")) {
                    Stepper(
                        "\(store.tr("v31_settings_workday_start")): \(TaskItem.formatMinutesOfDay(store.preferences.workdayStartMinutes))",
                        value: Binding(
                            get: { store.preferences.workdayStartMinutes },
                            set: { store.setWorkdayBounds(startMinutes: $0, endMinutes: store.preferences.workdayEndMinutes) }
                        ),
                        in: 300...900,
                        step: 30
                    )

                    Stepper(
                        "\(store.tr("v31_settings_workday_end")): \(TaskItem.formatMinutesOfDay(store.preferences.workdayEndMinutes))",
                        value: Binding(
                            get: { store.preferences.workdayEndMinutes },
                            set: { store.setWorkdayBounds(startMinutes: store.preferences.workdayStartMinutes, endMinutes: $0) }
                        ),
                        in: 720...1380,
                        step: 30
                    )

                    Toggle(store.tr("settings_biometric_lock_title"), isOn: $store.preferences.biometricLockEnabled)

                    Toggle(store.tr("notifications_daily_digest_channel"), isOn: Binding(
                        get: { store.preferences.dailyDigestEnabled },
                        set: { enabled in
                            store.preferences.dailyDigestEnabled = enabled
                            if enabled {
                                Task { _ = await NotificationReminderService.shared.requestPermissionIfNeeded() }
                            }
                            NotificationReminderService.shared.syncDailyDigest(
                                preferences: store.preferences,
                                todayTaskCount: store.todayTotalBadgeCount
                            )
                        }
                    ))
                }

                // 3. Firebase Cloud Sync
                Section(store.tr("settings_db_sync_section")) {
                    Toggle("Local-Only Mode", isOn: $store.preferences.localOnlyDbMode)

                    if let signedInUser = store.syncSnapshot.userEmailOrId {
                        HStack {
                            Image(systemName: "checkmark.icloud.fill")
                                .foregroundStyle(IOSPalette.logbookGreen)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(signedInUser)
                                    .font(.system(size: 14.5, weight: .semibold))
                                Text(store.syncSnapshot.status.rawValue)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Sync") {
                                store.syncNow()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button(role: .destructive) {
                            Task { await store.cloudSync.signOut() }
                        } label: {
                            Text(store.tr("auth_sign_out"))
                        }
                    } else {
                        Toggle("Merge Local Tasks on Sign-In", isOn: $mergeLocalOnLogin)

                        Button {
                            runAuth {
                                store.preferences.localOnlyDbMode = false
                                _ = try await store.cloudSync.signInWithGoogleBrowser(
                                    mergeLocalTasks: mergeLocalOnLogin,
                                    localOnlyMode: false
                                )
                            }
                        } label: {
                            HStack {
                                if isAuthBusy {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "globe")
                                }
                                Text(store.tr("auth_sign_in_google"))
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(isAuthBusy)

                        TextField(store.tr("auth_email_label"), text: $emailInput)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            .autocorrectionDisabled()

                        SecureField(store.tr("auth_password_label"), text: $passwordInput)

                        let emailEmpty = emailInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Button(store.tr("auth_login_email")) {
                            runAuth {
                                store.preferences.localOnlyDbMode = false
                                _ = try await store.cloudSync.signInEmail(
                                    email: emailInput,
                                    password: passwordInput,
                                    mergeLocalTasks: mergeLocalOnLogin,
                                    localOnlyMode: false
                                )
                            }
                        }
                        .disabled(isAuthBusy || emailEmpty)

                        Button(store.tr("auth_register_account")) {
                            runAuth {
                                store.preferences.localOnlyDbMode = false
                                _ = try await store.cloudSync.registerEmail(
                                    email: emailInput,
                                    password: passwordInput,
                                    mergeLocalTasks: mergeLocalOnLogin,
                                    localOnlyMode: false
                                )
                            }
                        }
                        .disabled(isAuthBusy || emailEmpty)

                        Button(store.tr("macos_instant_sync_btn")) {
                            runAuth {
                                store.preferences.localOnlyDbMode = false
                                _ = try await store.cloudSync.signInInstantEmail(
                                    email: emailInput,
                                    mergeLocalTasks: mergeLocalOnLogin,
                                    localOnlyMode: false
                                )
                            }
                        }
                        .disabled(isAuthBusy || emailEmpty)
                    }

                    if let msg = authMessage ?? store.syncSnapshot.errorMessage {
                        Text(msg)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                // 4. 2-Way Google Calendar Sync ("Thingsbook")
                Section(store.tr("v310_gcal_title")) {
                    Text(store.tr("v310_gcal_desc"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if store.googleCalendarConfig.isConnected {
                        Text(store.trf("v310_gcal_status_connected", store.googleCalendarConfig.accountEmail.isEmpty ? "Google" : store.googleCalendarConfig.accountEmail))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(IOSPalette.logbookGreen)

                        Toggle(store.tr("v310_gcal_opt_twoway"), isOn: Binding(
                            get: { store.googleCalendarConfig.twoWaySyncEnabled },
                            set: { store.updateGoogleCalendarSettings(twoWaySyncEnabled: $0) }
                        ))
                        Toggle(store.tr("v310_gcal_opt_timeblocks"), isOn: Binding(
                            get: { store.googleCalendarConfig.syncTimeblockedTasks },
                            set: { store.updateGoogleCalendarSettings(syncTimeblockedTasks: $0) }
                        ))
                        Toggle(store.tr("v310_gcal_opt_allday"), isOn: Binding(
                            get: { store.googleCalendarConfig.syncAllDayScheduledTasks },
                            set: { store.updateGoogleCalendarSettings(syncAllDayScheduledTasks: $0) }
                        ))
                        Toggle(store.tr("v310_gcal_opt_deadlines"), isOn: Binding(
                            get: { store.googleCalendarConfig.syncUnscheduledDeadlines },
                            set: { store.updateGoogleCalendarSettings(syncUnscheduledDeadlines: $0) }
                        ))

                        Picker(store.tr("v310_gcal_completed_label"), selection: Binding(
                            get: { store.googleCalendarConfig.completedTaskAction },
                            set: { store.updateGoogleCalendarSettings(completedTaskAction: $0) }
                        )) {
                            Text(store.tr("v310_gcal_completed_remove")).tag(GoogleCalendarCompletedAction.remove)
                            Text(store.tr("v310_gcal_completed_mark")).tag(GoogleCalendarCompletedAction.markDone)
                        }

                        Button {
                            store.syncGoogleCalendarNow(silent: false)
                        } label: {
                            HStack {
                                if store.isGoogleCalendarSyncing {
                                    ProgressView().controlSize(.small)
                                }
                                Text(store.tr("v310_gcal_sync_now_btn"))
                            }
                        }
                        .disabled(store.isGoogleCalendarSyncing)

                        Button(store.tr("v310_gcal_disconnect_btn"), role: .destructive) {
                            store.disconnectGoogleCalendar()
                        }
                    } else {
                        Button(store.tr("v310_gcal_connect_btn")) {
                            store.connectGoogleCalendar()
                        }
                    }
                }

                // 5. Google Tasks → Inbox Bridge
                Section("Google Tasks") {
                    Text(store.tr("v38_gtasks_desc"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if store.googleTasksConfig.isConnected {
                        if !store.googleTaskLists.isEmpty {
                            Picker(store.tr("v38_gtasks_list_label"), selection: Binding(
                                get: { store.googleTasksConfig.selectedListId },
                                set: { newId in
                                    let title = store.googleTaskLists.first(where: { $0.id == newId })?.title ?? ""
                                    store.updateGoogleTasksSettings(selectedListId: newId, selectedListTitle: title)
                                }
                            )) {
                                ForEach(store.googleTaskLists) { list in
                                    Text(list.title).tag(list.id)
                                }
                            }
                        }

                        Toggle(store.tr("v38_gtasks_auto_import_label"), isOn: Binding(
                            get: { store.googleTasksConfig.autoImportToInbox },
                            set: { store.updateGoogleTasksSettings(autoImportToInbox: $0) }
                        ))

                        Picker(store.tr("v38_gtasks_after_import_label"), selection: Binding(
                            get: { store.googleTasksConfig.postImportAction },
                            set: { store.updateGoogleTasksSettings(postImportAction: $0) }
                        )) {
                            Text(store.tr("v38_gtasks_after_complete")).tag(GoogleTasksPostImportAction.complete)
                            Text(store.tr("v38_gtasks_after_delete")).tag(GoogleTasksPostImportAction.delete)
                            Text(store.tr("v38_gtasks_after_keep")).tag(GoogleTasksPostImportAction.keepOpen)
                        }

                        Button(store.tr("v38_gtasks_refresh_btn")) {
                            store.refreshGoogleTasks(silent: false)
                        }

                        Button(store.tr("v38_gtasks_disconnect_btn"), role: .destructive) {
                            store.disconnectGoogleTasks()
                        }
                    } else {
                        Button(store.tr("v38_gtasks_connect_btn")) {
                            store.connectGoogleTasks()
                        }
                    }
                }

                // 6. Apple Calendar & Apple Reminders (iOS EventKit)
                Section(store.tr("settings_calendar_section")) {
                    Toggle(store.tr("settings_calendar_enable_title"), isOn: Binding(
                        get: { store.preferences.calendarEventsEnabled },
                        set: { enabled in
                            store.preferences.calendarEventsEnabled = enabled
                            if enabled {
                                Task {
                                    _ = await AppleCalendarService.shared.requestAccess()
                                    await store.refreshCalendarEvents()
                                }
                            }
                        }
                    ))

                    if store.preferences.calendarEventsEnabled {
                        ForEach(store.availableCalendars) { cal in
                            let selected = store.preferences.selectedCalendarIds.isEmpty
                                || store.preferences.selectedCalendarIds.contains(cal.id)
                            Button {
                                var ids = store.preferences.selectedCalendarIds.isEmpty
                                    ? store.availableCalendars.map(\.id)
                                    : store.preferences.selectedCalendarIds
                                if let idx = ids.firstIndex(of: cal.id) {
                                    ids.remove(at: idx)
                                } else {
                                    ids.append(cal.id)
                                }
                                store.preferences.selectedCalendarIds = ids
                                Task { await store.refreshCalendarEvents() }
                            } label: {
                                HStack {
                                    Circle()
                                        .fill(IOSPalette.colorFromHex(cal.colorHex))
                                        .frame(width: 10, height: 10)
                                    Text(cal.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(IOSPalette.accentBlue)
                                    }
                                }
                            }
                        }
                    }

                    if store.appleRemindersConfig.isEnabled {
                        Toggle(store.tr("v38_gtasks_auto_import_label"), isOn: Binding(
                            get: { store.appleRemindersConfig.autoImportToInbox },
                            set: { store.updateAppleRemindersSettings(autoImportToInbox: $0) }
                        ))
                        Button(store.tr("v39_reminders_refresh_btn")) {
                            store.refreshAppleReminders(silent: false)
                        }
                        Button(store.tr("v39_reminders_disable_btn"), role: .destructive) {
                            store.disconnectAppleReminders()
                        }
                    } else {
                        Button(store.tr("v39_reminders_enable_btn")) {
                            store.connectAppleReminders()
                        }
                    }
                }

                // 7. Gemini AI Key
                Section(store.tr("gemini_hub_title")) {
                    SecureField(store.tr("gemini_api_key_placeholder"), text: $geminiApiKey)
                        .onSubmit {
                            ThingsbookGeminiService.saveApiKey(geminiApiKey)
                        }
                    Button(store.tr("action_save")) {
                        ThingsbookGeminiService.saveApiKey(geminiApiKey)
                        store.showToast(store.tr("action_save"))
                    }
                }

                // 8. Encrypted .tbbackup & CSV Import/Export
                Section(store.tr("settings_csv_section")) {
                    SecureField(store.tr("backup_restore_enter_password"), text: $backupPassword)

                    Button(store.tr("backup_create_button")) {
                        let pwd = backupPassword.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let res = try? store.buildBackupExportData(password: pwd.isEmpty ? nil : pwd) {
                            exportedDoc = IOSExportBinaryDocument(data: res.data)
                            exportedFileName = res.fileName
                            isFileExporterOpen = true
                        }
                    }

                    Button(store.tr("backup_restore_button")) {
                        isBackupImporterOpen = true
                    }

                    Button(store.tr("settings_csv_export")) {
                        if let res = try? store.buildCsvExportData() {
                            exportedDoc = IOSExportBinaryDocument(data: res.data)
                            exportedFileName = res.fileName
                            isFileExporterOpen = true
                        }
                    }

                    Button(store.tr("settings_csv_import")) {
                        isCsvImporterOpen = true
                    }
                }

                // 9. App Version & Sideload Updates (.ipa / SideStore / AltStore)
                Section(store.tr("settings_updates_section")) {
                    HStack {
                        Text("Thingsbook iOS")
                        Spacer()
                        Text("v\(AppUpdateService.displayVersion) (\(AppUpdateService.currentBuildNumber))")
                            .foregroundStyle(.secondary)
                    }

                    Toggle(store.tr("settings_updates_auto_title"), isOn: $store.preferences.autoUpdateCheckEnabled)

                    Button {
                        isCheckingUpdates = true
                        Task {
                            let res = await store.performManualUpdateCheckResult()
                            await MainActor.run {
                                isCheckingUpdates = false
                                switch res {
                                case .success(let info):
                                    if info == nil {
                                        updateStatusNote = store.trf("settings_updates_up_to_date", AppUpdateService.displayVersion)
                                    } else {
                                        updateStatusNote = nil
                                    }
                                case .failure(let err):
                                    updateStatusNote = store.trf("settings_updates_check_failed", err.localizedDescription)
                                }
                            }
                        }
                    } label: {
                        HStack {
                            if isCheckingUpdates {
                                ProgressView().controlSize(.small)
                            }
                            Text(store.tr("settings_updates_search_btn"))
                        }
                    }

                    if let updateStatusNote {
                        Text(updateStatusNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if let update = store.availableUpdate {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.trf("settings_updates_available_title", update.versionString, AppUpdateService.displayVersion))
                                .font(.subheadline.weight(.semibold))

                            if let sideURL = AppUpdateService.sideStoreInstallURL(for: update) {
                                Button("Install via SideStore") {
                                    UIApplication.shared.open(sideURL)
                                }
                            }

                            if let altURL = AppUpdateService.altStoreInstallURL(for: update) {
                                Button("Install via AltStore") {
                                    UIApplication.shared.open(altURL)
                                }
                            }

                            Button(store.tr("settings_updates_open_github_btn")) {
                                AppUpdateService.openDirectDownloadOrReleasePage(update)
                            }
                        }
                    }
                }
            }
            .navigationTitle(store.tr("settings_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("action_done")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                geminiApiKey = ThingsbookGeminiService.storedApiKey()
            }
            .fileExporter(
                isPresented: $isFileExporterOpen,
                document: exportedDoc,
                contentType: .data,
                defaultFilename: exportedFileName
            ) { _ in }
            .fileImporter(
                isPresented: $isBackupImporterOpen,
                allowedContentTypes: [.data, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    store.importBackupFromURL(first)
                }
            }
            .fileImporter(
                isPresented: $isCsvImporterOpen,
                allowedContentTypes: [.commaSeparatedText, .plainText],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    store.importCsvFromURL(first)
                }
            }
        }
    }

    private func runAuth(_ block: @escaping () async throws -> Void) {
        isAuthBusy = true
        authMessage = nil
        Task {
            do {
                try await block()
                await MainActor.run {
                    isAuthBusy = false
                }
            } catch {
                await MainActor.run {
                    isAuthBusy = false
                    authMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Gemini Intelligence Hub Sheet

struct IOSGeminiAssistantSheet: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: GeminiSheetTab = .brainDump
    @State private var brainDumpInput = ""
    @State private var brainDumpDrafts: [BrainDumpTaskDraft] = []
    @State private var architectGoal = ""
    @State private var blueprint: ProjectBlueprintResponse?
    @State private var dayPlan: DayTimeblockPlanResponse?
    @State private var reflection: LogbookReflectionResponse?
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $activeTab) {
                        Text("Brain Dump").tag(GeminiSheetTab.brainDump)
                        Text("Architect").tag(GeminiSheetTab.projectArchitect)
                        Text("Day Plan").tag(GeminiSheetTab.planMyDay)
                        Text("Logbook").tag(GeminiSheetTab.logbookReview)
                    }
                    .pickerStyle(.segmented)
                }

                switch activeTab {
                case .brainDump:
                    Section(store.tr("gemini_brain_dump_title")) {
                        TextField(store.tr("gemini_brain_dump_placeholder"), text: $brainDumpInput, axis: .vertical)
                            .lineLimit(4...10)
                        Button {
                            runBrainDump()
                        } label: {
                            HStack {
                                if isWorking { ProgressView().controlSize(.small) }
                                Text(store.tr("gemini_brain_dump_action"))
                            }
                        }
                        .disabled(isWorking || brainDumpInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !brainDumpDrafts.isEmpty {
                        Section {
                            ForEach(brainDumpDrafts) { draft in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(draft.title).font(.headline)
                                    if !draft.notes.isEmpty {
                                        Text(draft.notes).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Button(store.tr("macos_action_add")) {
                                importBrainDump()
                            }
                            .fontWeight(.bold)
                        }
                    }

                case .projectArchitect:
                    Section(store.tr("gemini_project_architect_title")) {
                        TextField(store.tr("gemini_project_architect_placeholder"), text: $architectGoal, axis: .vertical)
                            .lineLimit(3...8)
                        Button {
                            runArchitect()
                        } label: {
                            HStack {
                                if isWorking { ProgressView().controlSize(.small) }
                                Text(store.tr("gemini_project_architect_action"))
                            }
                        }
                        .disabled(isWorking || architectGoal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let bp = blueprint {
                        Section(bp.projectTitle) {
                            ForEach(bp.headings) { h in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(h.title).font(.subheadline.weight(.bold))
                                    ForEach(h.tasks, id: \.self) { t in
                                        Text("• \(t)").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Button(store.tr("macos_action_create")) {
                                _ = store.createProjectFromBlueprint(bp)
                                dismiss()
                            }
                            .fontWeight(.bold)
                        }
                    }

                case .planMyDay:
                    Section(store.tr("v2_timeline_view")) {
                        Button {
                            runDayPlan()
                        } label: {
                            HStack {
                                if isWorking { ProgressView().controlSize(.small) }
                                Text("Generate Today Timeblocks")
                            }
                        }
                        .disabled(isWorking)

                        if let plan = dayPlan {
                            if !plan.summary.isEmpty {
                                Text(plan.summary)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(plan.blocks) { block in
                                let title = store.task(byId: block.taskId)?.title ?? block.taskId
                                HStack {
                                    Text(TaskItem.formatMinutesOfDay(block.startMinutes))
                                        .font(.caption.monospaced().weight(.bold))
                                        .foregroundStyle(IOSPalette.accentBlue)
                                    Text(title)
                                        .font(.subheadline)
                                }
                            }
                            if !plan.blocks.isEmpty {
                                Button(store.tr("action_save")) {
                                    store.applyGeminiDayPlan(plan.blocks)
                                    dismiss()
                                }
                                .fontWeight(.bold)
                            }
                        }
                    }

                case .logbookReview:
                    Section(store.tr("gemini_logbook_review_title")) {
                        Button {
                            runReflection()
                        } label: {
                            HStack {
                                if isWorking { ProgressView().controlSize(.small) }
                                Text(store.tr("gemini_logbook_review_action"))
                            }
                        }
                        .disabled(isWorking || store.logbookTasks.isEmpty)

                        if let ref = reflection {
                            Text(ref.summaryParagraph)
                                .font(.body)
                            ForEach(ref.suggestedFocusTasks, id: \.self) { suggestion in
                                Button {
                                    _ = try? store.database.createTask(title: suggestion, scheduleState: .today, whenDate: DateEpochConverter.startOfDayMillis(for: Date()))
                                    store.reloadSnapshot()
                                    store.triggerImmediateCloudSync()
                                } label: {
                                    Label(suggestion, systemImage: "plus.circle")
                                }
                            }
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }
            }
            .navigationTitle(store.tr("gemini_hub_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_done")) { dismiss() }
                }
            }
            .onAppear {
                activeTab = store.geminiInitialTab
            }
        }
    }

    private func runBrainDump() {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let res = try await ThingsbookGeminiService.parseBrainDumpToTasks(
                    rawBrainDump: brainDumpInput,
                    lang: store.preferences.language
                )
                await MainActor.run {
                    brainDumpDrafts = res
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }

    private func importBrainDump() {
        let sodToday = Calendar.current.startOfDay(for: Date())
        for d in brainDumpDrafts {
            let wm = d.whenDaysOffset.flatMap { off in
                Calendar.current.date(byAdding: .day, value: off, to: sodToday).map { DateEpochConverter.startOfDayMillis(for: $0) }
            }
            let dm = d.deadlineDaysOffset.flatMap { off in
                Calendar.current.date(byAdding: .day, value: off, to: sodToday).map { DateEpochConverter.startOfDayMillis(for: $0) }
            }
            _ = try? store.database.createTask(
                title: d.title,
                notes: d.notes,
                scheduleState: d.scheduleState,
                whenDate: wm,
                deadline: dm,
                checklistTitles: d.checklist
            )
        }
        store.reloadSnapshot()
        store.triggerImmediateCloudSync()
        dismiss()
    }

    private func runArchitect() {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let bp = try await ThingsbookGeminiService.generateProjectBlueprint(
                    goalPrompt: architectGoal,
                    lang: store.preferences.language
                )
                await MainActor.run {
                    blueprint = bp
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }

    private func runDayPlan() {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let plan = try await store.generateGeminiDayPlan(includeAlreadyScheduled: false)
                await MainActor.run {
                    dayPlan = plan
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }

    private func runReflection() {
        isWorking = true
        errorMessage = nil
        let titles = store.logbookTasks.map(\.title)
        Task {
            do {
                let res = try await ThingsbookGeminiService.generateLogbookReflection(
                    completedTaskTitles: titles,
                    lang: store.preferences.language
                )
                await MainActor.run {
                    reflection = res
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }
}

// MARK: - Guided Weekly Review Sheet

struct IOSWeeklyReviewSheet: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(store.tr("v2_review_step_inbox")) {
                    if store.inboxTasks.isEmpty {
                        Label(store.tr("v2_review_inbox_zero"), systemImage: "checkmark.seal.fill")
                            .foregroundStyle(IOSPalette.logbookGreen)
                    } else {
                        ForEach(store.inboxTasks) { task in
                            HStack {
                                Text(task.title.isEmpty ? store.tr("macos_untitled_todo") : task.title)
                                Spacer()
                                Button(store.tr("view_today")) {
                                    store.scheduleTasks([task.id], to: .today)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Section(store.tr("v2_review_step_projects")) {
                    if store.stalledProjects.isEmpty {
                        Text(store.tr("empty_view")).foregroundStyle(.secondary)
                    } else {
                        ForEach(store.stalledProjects) { proj in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(proj.title).font(.headline)
                                    Text(store.tr("v2_requires_review_badge"))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Button(store.tr("v2_mark_reviewed")) {
                                    store.markProjectReviewed(proj.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        IOSHaptics.taskCompleted()
                        store.completeWeeklyReview()
                        dismiss()
                    } label: {
                        Text(store.tr("v2_complete_weekly_review"))
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle(store.tr("v2_weekly_review_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_done")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Project Templates & Markdown/External Importer Sheet

struct IOSTemplatesSheet: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.dismiss) private var dismiss

    @State private var outlineText = ""
    @State private var isExternalImporterOpen = false

    var body: some View {
        let starterTemplates = ProjectTemplate.builtInStarterTemplates(for: store.preferences.language.resolvedCode)

        NavigationStack {
            List {
                if !store.projectTemplates.isEmpty {
                    Section(store.tr("v2_my_templates")) {
                        ForEach(store.projectTemplates) { tpl in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tpl.title).font(.headline)
                                    if !tpl.notes.isEmpty {
                                        Text(tpl.notes).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button(store.tr("macos_action_create")) {
                                    _ = store.createProjectFromTemplate(tpl)
                                    store.reloadSnapshot()
                                    store.triggerImmediateCloudSync()
                                    dismiss()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    store.deleteCustomTemplate(tpl.id)
                                    store.reloadSnapshot()
                                } label: {
                                    Label(store.tr("action_delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                Section(store.tr("v2_starter_templates")) {
                    ForEach(starterTemplates) { tpl in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tpl.title).font(.headline)
                                Text(tpl.notes).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(store.tr("macos_action_create")) {
                                _ = store.createProjectFromTemplate(tpl)
                                store.reloadSnapshot()
                                store.triggerImmediateCloudSync()
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                Section("Markdown / JSON Outline") {
                    TextField("# Project Title\n## Phase 1\n- Task A", text: $outlineText, axis: .vertical)
                        .lineLimit(4...10)
                    Button(store.tr("macos_action_create")) {
                        if store.importProjectFromOutline(outlineText) != nil {
                            store.reloadSnapshot()
                            store.triggerImmediateCloudSync()
                            dismiss()
                        }
                    }
                    .disabled(outlineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Import Asana / Planner File") {
                        isExternalImporterOpen = true
                    }
                }
            }
            .navigationTitle(store.tr("v2_templates_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_done")) { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $isExternalImporterOpen,
                allowedContentTypes: [.commaSeparatedText, .json, .data, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    if store.importExternalProjectFileURL(first) {
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Project, Area, Perspective & Tag Editors

struct IOSProjectEditorSheet: View {
    @ObservedObject var store: ThingsbookStore
    let existingProject: Project?
    let defaultAreaId: String?
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var notes: String
    @State private var areaId: String
    @State private var hasDeadline: Bool
    @State private var deadlineDate: Date
    @State private var isPrivate: Bool

    init(store: ThingsbookStore, existingProject: Project?, defaultAreaId: String?) {
        self.store = store
        self.existingProject = existingProject
        self.defaultAreaId = defaultAreaId
        _title = State(initialValue: existingProject?.title ?? "")
        _notes = State(initialValue: existingProject?.notes ?? "")
        _areaId = State(initialValue: existingProject?.areaId ?? defaultAreaId ?? "")
        _hasDeadline = State(initialValue: existingProject?.deadline != nil)
        _deadlineDate = State(initialValue: existingProject?.deadline.map { DateEpochConverter.date(fromMillis: $0) } ?? Date())
        _isPrivate = State(initialValue: existingProject?.isPrivate ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(store.tr("entity_project"), text: $title)
                    TextField(store.tr("entity_todo"), text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }

                Section {
                    if !store.areas.isEmpty {
                        Picker(store.tr("entity_area"), selection: $areaId) {
                            Text("—").tag("")
                            ForEach(store.areas) { area in
                                Text(area.title).tag(area.id)
                            }
                        }
                    }

                    Toggle(store.tr("action_deadline"), isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker(store.tr("action_deadline"), selection: $deadlineDate, displayedComponents: .date)
                    }

                    Toggle(store.tr("v37_private_badge"), isOn: $isPrivate)
                }
            }
            .navigationTitle(existingProject == nil ? store.tr("entity_new_project") : store.tr("entity_project"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existingProject == nil ? store.tr("macos_action_create") : store.tr("action_save")) {
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        let dl = hasDeadline ? DateEpochConverter.startOfDayMillis(for: deadlineDate) : nil
                        let resolvedArea = areaId.isEmpty ? nil : areaId
                        if var proj = existingProject {
                            proj.title = clean
                            proj.notes = notes
                            proj.areaId = resolvedArea
                            proj.deadline = dl
                            proj.isPrivate = isPrivate
                            try? store.database.updateProject(proj)
                        } else if var created = try? store.database.createProject(
                            title: clean,
                            notes: notes,
                            areaId: resolvedArea,
                            deadline: dl
                        ) {
                            if isPrivate {
                                created.isPrivate = true
                                try? store.database.updateProject(created)
                            }
                        }
                        store.reloadSnapshot()
                        store.triggerImmediateCloudSync()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct IOSAreaEditorSheet: View {
    @ObservedObject var store: ThingsbookStore
    let existingArea: Area?
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var isPrivate: Bool
    @State private var errorText: String?

    init(store: ThingsbookStore, existingArea: Area?) {
        self.store = store
        self.existingArea = existingArea
        _title = State(initialValue: existingArea?.title ?? "")
        _isPrivate = State(initialValue: existingArea?.isPrivate ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(store.tr("entity_area"), text: $title)
                    Toggle(store.tr("v37_private_badge"), isOn: $isPrivate)
                    if let errorText {
                        Text(errorText).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(existingArea == nil ? store.tr("entity_new_area") : store.tr("areas_rename_label"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existingArea == nil ? store.tr("macos_action_create") : store.tr("action_save")) {
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        do {
                            if var area = existingArea {
                                area.title = clean
                                area.isPrivate = isPrivate
                                try store.database.updateArea(area)
                            } else {
                                var created = try store.database.createArea(title: clean)
                                if isPrivate {
                                    created.isPrivate = true
                                    try store.database.updateArea(created)
                                }
                            }
                            store.reloadSnapshot()
                            store.triggerImmediateCloudSync()
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct IOSPerspectiveEditorSheet: View {
    @ObservedObject var store: ThingsbookStore
    let existing: SavedPerspective?
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var selectedTagIds: Set<String>
    @State private var actionableOnly: Bool
    @State private var inProgressOnly: Bool
    @State private var areaId: String

    init(store: ThingsbookStore, existing: SavedPerspective?) {
        self.store = store
        self.existing = existing
        _title = State(initialValue: existing?.title ?? "")
        _selectedTagIds = State(initialValue: Set(existing?.categoryIds ?? []))
        _actionableOnly = State(initialValue: existing?.actionableOnly ?? false)
        _inProgressOnly = State(initialValue: existing?.inProgressOnly ?? false)
        _areaId = State(initialValue: existing?.areaId ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(store.tr("v30_perspective_title_placeholder"), text: $title)
                    Toggle(store.tr("v30_perspective_actionable_only"), isOn: $actionableOnly)
                    Toggle(store.tr("v33_filter_in_progress_only"), isOn: $inProgressOnly)
                    if !store.areas.isEmpty {
                        Picker(store.tr("entity_area"), selection: $areaId) {
                            Text("—").tag("")
                            ForEach(store.areas) { area in
                                Text(area.title).tag(area.id)
                            }
                        }
                    }
                }

                if !store.sortedTags.isEmpty {
                    Section(store.tr("entity_tags")) {
                        ForEach(store.sortedTags) { tag in
                            let selected = selectedTagIds.contains(tag.id)
                            Button {
                                if selected { selectedTagIds.remove(tag.id) } else { selectedTagIds.insert(tag.id) }
                            } label: {
                                HStack {
                                    Text("#\(tag.title)").foregroundStyle(.primary)
                                    Spacer()
                                    if selected { Image(systemName: "checkmark").foregroundStyle(IOSPalette.accentBlue) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? store.tr("v30_perspective_new") : store.tr("v30_perspective_edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("v30_perspective_save")) {
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        let persp = SavedPerspective(
                            id: existing?.id ?? UUID().uuidString,
                            title: clean,
                            categoryIds: Array(selectedTagIds),
                            areaId: areaId.isEmpty ? nil : areaId,
                            actionableOnly: actionableOnly,
                            sortOrder: existing?.sortOrder ?? Double(store.sortedPerspectives.count * 10),
                            inProgressOnly: inProgressOnly
                        )
                        store.savePerspective(persp)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct IOSTagManagerSheet: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.dismiss) private var dismiss
    @State private var newTagName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(store.tr("entity_tag"), text: $newTagName)
                            .onSubmit(addTag)
                        Button(store.tr("macos_action_add"), action: addTag)
                            .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section(store.tr("entity_tags")) {
                    if store.sortedTags.isEmpty {
                        Text(store.tr("tags_empty_hint"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.sortedTags) { tag in
                            HStack {
                                Text("#\(tag.title)")
                                Spacer()
                                let count = store.tagUsageCounts[tag.id] ?? 0
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    try? store.database.deleteTag(tag.id)
                                    store.reloadSnapshot()
                                    store.triggerImmediateCloudSync()
                                } label: {
                                    Label(store.tr("action_delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(store.tr("entity_tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("action_done")) { dismiss() }
                }
            }
        }
    }

    private func addTag() {
        let clean = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        _ = try? store.database.createOrUpdateTag(title: clean, shortcut: nil)
        newTagName = ""
        store.reloadSnapshot()
        store.triggerImmediateCloudSync()
    }
}
