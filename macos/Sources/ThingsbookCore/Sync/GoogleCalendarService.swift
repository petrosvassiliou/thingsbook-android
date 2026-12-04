#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import AuthenticationServices
import CryptoKit
import Darwin
import Foundation

public enum GoogleCalendarCompletedAction: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case remove = "REMOVE"
    case markDone = "MARK_DONE"

    public var id: String { rawValue }
}

public struct GoogleCalendarConfigEnvelope: Codable, Equatable, Sendable {
    public var clientId: String
    public var clientSecret: String
    public var refreshToken: String
    public var accountEmail: String
    public var calendarId: String
    public var calendarSummary: String
    public var syncEnabled: Bool
    public var syncTimeblockedTasks: Bool
    public var syncAllDayScheduledTasks: Bool
    public var syncUnscheduledDeadlines: Bool
    public var twoWaySyncEnabled: Bool
    public var completedTaskAction: GoogleCalendarCompletedAction
    public var lastSyncedAt: Int64
    public var updatedAt: Int64

    public init(
        clientId: String = GoogleTasksService.builtInClientId,
        clientSecret: String = "",
        refreshToken: String = "",
        accountEmail: String = "",
        calendarId: String = "",
        calendarSummary: String = GoogleCalendarService.managedCalendarName,
        syncEnabled: Bool = true,
        syncTimeblockedTasks: Bool = true,
        syncAllDayScheduledTasks: Bool = true,
        syncUnscheduledDeadlines: Bool = true,
        twoWaySyncEnabled: Bool = true,
        completedTaskAction: GoogleCalendarCompletedAction = .remove,
        lastSyncedAt: Int64 = 0,
        updatedAt: Int64 = 0
    ) {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientId = trimmedId.isEmpty ? GoogleTasksService.builtInClientId : trimmedId
        self.clientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.refreshToken = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountEmail = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        self.calendarId = calendarId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSummary = calendarSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.calendarSummary = trimmedSummary.isEmpty ? GoogleCalendarService.managedCalendarName : trimmedSummary
        self.syncEnabled = syncEnabled
        self.syncTimeblockedTasks = syncTimeblockedTasks
        self.syncAllDayScheduledTasks = syncAllDayScheduledTasks
        self.syncUnscheduledDeadlines = syncUnscheduledDeadlines
        self.twoWaySyncEnabled = twoWaySyncEnabled
        self.completedTaskAction = completedTaskAction
        self.lastSyncedAt = lastSyncedAt
        self.updatedAt = updatedAt
    }

    public var effectiveClientId: String {
        let clean = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? GoogleTasksService.builtInClientId : clean
    }

    public var isConnected: Bool {
        !refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func merged(with remote: GoogleCalendarConfigEnvelope) -> GoogleCalendarConfigEnvelope {
        let winner = remote.updatedAt > self.updatedAt ? remote : self
        var merged = winner
        if merged.calendarId.isEmpty {
            merged.calendarId = self.calendarId.isEmpty ? remote.calendarId : self.calendarId
        }
        merged.lastSyncedAt = max(self.lastSyncedAt, remote.lastSyncedAt)
        return merged
    }
}

public struct GoogleCalendarDesiredEvent: Equatable, Sendable {
    public let eventId: String
    public let taskId: String
    public let kind: String
    public let summary: String
    public let descriptionText: String
    public let isAllDay: Bool
    public let startDateYmd: String?
    public let endExclusiveDateYmd: String?
    public let startEpochMillis: Int64?
    public let endEpochMillis: Int64?
    public let timeZoneIdentifier: String
    public let scheduleFingerprint: String
    public let syncSignature: String
    public let taskUpdatedAt: Int64
}

public struct GoogleCalendarRemoteEvent: Equatable, Sendable {
    public let eventId: String
    public let status: String
    public let taskId: String?
    public let kind: String
    public let summary: String
    public let isAllDay: Bool
    public let startDateYmd: String?
    public let endExclusiveDateYmd: String?
    public let startEpochMillis: Int64?
    public let endEpochMillis: Int64?
    public let pushedFingerprint: String
    public let syncSignature: String
    public let pushedTaskUpdatedAt: Int64
    public let remoteUpdatedMillis: Int64

    public func currentScheduleFingerprint(calendar: Calendar = .current) -> String {
        if isAllDay {
            let s = startDateYmd ?? ""
            let e = endExclusiveDateYmd ?? ""
            let prefix = kind == "DEADLINE" ? "DEADLINE" : "ALLDAY"
            return "\(prefix)|\(s)|\(e)"
        } else if let startMs = startEpochMillis, let endMs = endEpochMillis {
            let startDate = DateEpochConverter.date(fromMillis: startMs)
            let day = DateEpochConverter.epochDay(for: startDate, calendar: calendar)
            let ymd = GoogleCalendarService.formatYmd(fromEpochDay: day, calendar: calendar)
            let comps = calendar.dateComponents([.hour, .minute], from: startDate)
            let startMins = min(1439, max(0, (comps.hour ?? 0) * 60 + (comps.minute ?? 0)))
            let durationMins = min(720, max(5, Int((max(startMs, endMs) - startMs) / 60_000)))
            return "TIMED|\(ymd)|\(startMins)|\(durationMins)"
        }
        return ""
    }
}

public struct GoogleCalendarTaskPullUpdate: Equatable, Sendable {
    public let taskId: String
    public let nextScheduleState: ScheduleState
    public let nextWhenMillis: Int64?
    public let nextDeadlineMillis: Int64?
    public let nextScheduledStartMinutes: Int?
    public let nextDurationMinutes: Int?
    public let appliedAtMillis: Int64
}

public struct GoogleCalendarSyncSummary: Equatable, Sendable {
    public let calendarId: String
    public let pushedCount: Int
    public let deletedCount: Int
    public let pulledUpdates: [GoogleCalendarTaskPullUpdate]
}

public enum GoogleCalendarError: LocalizedError {
    case authorizationCancelled
    case authorizationFailed(String)
    case tokenExchangeFailed(String)
    case apiError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .authorizationCancelled:
            return "Google Calendar authorization was cancelled."
        case .authorizationFailed(let msg):
            return msg
        case .tokenExchangeFailed(let msg):
            return msg
        case .apiError(let code, let msg):
            return "Google Calendar API error (\(code)): \(msg)"
        }
    }
}

@MainActor
private final class GoogleCalendarWebAuthAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleCalendarWebAuthAnchorProvider()
    var activeSession: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(AppKit)
        return NSApp?.keyWindow ?? NSApp?.windows.first ?? ASPresentationAnchor()
        #elseif canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWin = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWin
        }
        if let anyWin = scenes.flatMap(\.windows).first {
            return anyWin
        }
        return ASPresentationAnchor()
        #else
        return ASPresentationAnchor()
        #endif
    }
}

public actor GoogleCalendarService {
    public static let shared = GoogleCalendarService()
    public static let managedCalendarName = "Thingsbook"
    public static let oauthScope = "https://www.googleapis.com/auth/calendar.app.created https://www.googleapis.com/auth/userinfo.email"

    private static let defaultsEnvelopeKey = "thingsbook_macos_google_calendar_config_v1"
    private static let keychainRefreshAccount = "google_calendar_refresh_token_v1"
    private static let keychainSecretAccount = "google_calendar_client_secret_v1"

    private let session: URLSession
    private var cachedAccessToken: String?
    private var accessTokenExpiresAtMillis: Int64 = 0

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Echo Suppression & Deterministic IDs

    public static func isManagedThingsbookCalendarTitle(_ rawTitle: String) -> Bool {
        rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(managedCalendarName) == .orderedSame
    }

    /// Generates a deterministic 42-char base32hex-valid Google Calendar event ID (`[0-9a-v]`).
    public static func deterministicEventId(forTaskId taskId: String) -> String {
        let normalized = "tbcal:" + taskId.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "tb" + String(hex.prefix(40))
    }

    public static func shortSha256Hex(_ input: String, length: Int = 24) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(max(8, length)))
    }

    public static func formatYmd(fromEpochDay epochDay: Int, calendar: Calendar = .current) -> String {
        let date = DateEpochConverter.date(fromEpochDay: epochDay, calendar: calendar)
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    public static func parseYmdToEpochDay(_ ymd: String?, calendar: Calendar = .current) -> Int? {
        guard let ymd else { return nil }
        let parts = ymd.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              let localDate = calendar.date(from: DateComponents(year: y, month: m, day: d)) else {
            return nil
        }
        return DateEpochConverter.epochDay(for: localDate, calendar: calendar)
    }

    // MARK: - Pure Desired Event & 2-Way Pull Planner

    public static func buildDesiredEventPayload(
        for task: TaskItem,
        config: GoogleCalendarConfigEnvelope,
        todayMillis: Int64,
        calendar: Calendar = .current
    ) -> GoogleCalendarDesiredEvent? {
        guard !task.isDeleted else { return nil }
        if task.status != .open {
            guard task.status == .completed, config.completedTaskAction == .markDone else {
                return nil
            }
        }

        let todayDay = DateEpochConverter.epochDay(forMillis: todayMillis, calendar: calendar)
        let minHorizonDay = todayDay - 14
        let maxHorizonDay = todayDay + 365
        let tzId = calendar.timeZone.identifier

        let rawTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseTitle = rawTitle.isEmpty ? "To-Do" : rawTitle

        var descLines: [String] = []
        let cleanNotes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanNotes.isEmpty {
            descLines.append(cleanNotes)
        }
        let activeChecklist = task.checklistItems.filter { !$0.isDeleted }.sorted { $0.sortOrder < $1.sortOrder }
        if !activeChecklist.isEmpty {
            let formattedItems = activeChecklist.map { item in
                "\(item.isCompleted ? "☑" : "☐") \(item.title)"
            }.joined(separator: "\n")
            descLines.append(formattedItems)
        }
        descLines.append("🔗 thingsbook://task/\(task.id)")
        let descriptionText = descLines.joined(separator: "\n\n")
        let evId = deterministicEventId(forTaskId: task.id)

        // 1. Timed Timeblock
        if let whenMs = task.whenDate,
           let startMins = task.scheduledStartMinutes,
           config.syncTimeblockedTasks {
            let whenDay = DateEpochConverter.epochDay(forMillis: whenMs, calendar: calendar)
            guard whenDay >= minHorizonDay && whenDay <= maxHorizonDay else { return nil }
            let dayDate = DateEpochConverter.date(fromEpochDay: whenDay, calendar: calendar)
            let safeMins = min(1439, max(0, startMins))
            let startHour = safeMins / 60
            let startMin = safeMins % 60
            guard let startDate = calendar.date(bySettingHour: startHour, minute: startMin, second: 0, of: dayDate) else {
                return nil
            }
            let durationMins = min(720, max(5, task.durationMinutes ?? 30))
            let endDate = startDate.addingTimeInterval(TimeInterval(durationMins * 60))
            let startEpoch = Int64(startDate.timeIntervalSince1970 * 1000.0)
            let endEpoch = Int64(endDate.timeIntervalSince1970 * 1000.0)
            let ymd = formatYmd(fromEpochDay: whenDay, calendar: calendar)
            let summary = task.status == .completed ? "✓ \(baseTitle)" : baseTitle
            let fp = "TIMED|\(ymd)|\(safeMins)|\(durationMins)"
            let sig = shortSha256Hex("\(fp)|\(summary)|\(descriptionText)|\(task.status.rawValue)")
            return GoogleCalendarDesiredEvent(
                eventId: evId,
                taskId: task.id,
                kind: "TIMED",
                summary: summary,
                descriptionText: descriptionText,
                isAllDay: false,
                startDateYmd: nil,
                endExclusiveDateYmd: nil,
                startEpochMillis: startEpoch,
                endEpochMillis: endEpoch,
                timeZoneIdentifier: tzId,
                scheduleFingerprint: fp,
                syncSignature: sig,
                taskUpdatedAt: task.updatedAt
            )
        }

        // 2. All-Day / Multi-Day Scheduled Task (Today, This Evening, Upcoming)
        if let whenMs = task.whenDate,
           task.scheduledStartMinutes == nil,
           config.syncAllDayScheduledTasks,
           (task.scheduleState == .today || task.scheduleState == .thisEvening || task.scheduleState == .upcoming) {
            let startDay = DateEpochConverter.epochDay(forMillis: whenMs, calendar: calendar)
            let endInclusiveDay = max(
                startDay,
                task.deadline.map { DateEpochConverter.epochDay(forMillis: $0, calendar: calendar) } ?? startDay
            )
            guard endInclusiveDay >= minHorizonDay && startDay <= maxHorizonDay else { return nil }
            let startYmd = formatYmd(fromEpochDay: startDay, calendar: calendar)
            let endExclusiveYmd = formatYmd(fromEpochDay: endInclusiveDay + 1, calendar: calendar)
            let summary = task.status == .completed ? "✓ \(baseTitle)" : baseTitle
            let fp = "ALLDAY|\(startYmd)|\(endExclusiveYmd)"
            let sig = shortSha256Hex("\(fp)|\(summary)|\(descriptionText)|\(task.status.rawValue)")
            return GoogleCalendarDesiredEvent(
                eventId: evId,
                taskId: task.id,
                kind: "ALLDAY",
                summary: summary,
                descriptionText: descriptionText,
                isAllDay: true,
                startDateYmd: startYmd,
                endExclusiveDateYmd: endExclusiveYmd,
                startEpochMillis: nil,
                endEpochMillis: nil,
                timeZoneIdentifier: tzId,
                scheduleFingerprint: fp,
                syncSignature: sig,
                taskUpdatedAt: task.updatedAt
            )
        }

        // 3. Unscheduled Deadline / Milestone
        if task.whenDate == nil,
           let dlMs = task.deadline,
           config.syncUnscheduledDeadlines {
            let dlDay = DateEpochConverter.epochDay(forMillis: dlMs, calendar: calendar)
            guard dlDay >= minHorizonDay && dlDay <= maxHorizonDay else { return nil }
            let startYmd = formatYmd(fromEpochDay: dlDay, calendar: calendar)
            let endExclusiveYmd = formatYmd(fromEpochDay: dlDay + 1, calendar: calendar)
            let marker = task.isMilestone ? "◆ " : "🚩 "
            let markedTitle = (baseTitle.hasPrefix("◆") || baseTitle.hasPrefix("🚩")) ? baseTitle : "\(marker)\(baseTitle)"
            let summary = task.status == .completed ? "✓ \(markedTitle)" : markedTitle
            let fp = "DEADLINE|\(startYmd)|\(endExclusiveYmd)"
            let sig = shortSha256Hex("\(fp)|\(summary)|\(descriptionText)|\(task.status.rawValue)")
            return GoogleCalendarDesiredEvent(
                eventId: evId,
                taskId: task.id,
                kind: "DEADLINE",
                summary: summary,
                descriptionText: descriptionText,
                isAllDay: true,
                startDateYmd: startYmd,
                endExclusiveDateYmd: endExclusiveYmd,
                startEpochMillis: nil,
                endEpochMillis: nil,
                timeZoneIdentifier: tzId,
                scheduleFingerprint: fp,
                syncSignature: sig,
                taskUpdatedAt: task.updatedAt
            )
        }

        return nil
    }

    public static func computePullUpdateIfChangedInCalendar(
        remoteEvent: GoogleCalendarRemoteEvent,
        localTask: TaskItem,
        config: GoogleCalendarConfigEnvelope,
        whenEndDateMode: WhenEndDateMode,
        todayMillis: Int64,
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0),
        calendar: Calendar = .current
    ) -> GoogleCalendarTaskPullUpdate? {
        guard config.twoWaySyncEnabled,
              localTask.status == .open,
              !localTask.isDeleted,
              remoteEvent.status.lowercased() != "cancelled",
              !remoteEvent.pushedFingerprint.isEmpty else {
            return nil
        }

        let currentRemoteFp = remoteEvent.currentScheduleFingerprint(calendar: calendar)
        guard !currentRemoteFp.isEmpty, currentRemoteFp != remoteEvent.pushedFingerprint else {
            return nil
        }

        // If local task was modified strictly after both our last push and Google's event timestamp, local wins.
        let remoteHorizon = max(remoteEvent.pushedTaskUpdatedAt, remoteEvent.remoteUpdatedMillis)
        if remoteHorizon > 0 && localTask.updatedAt > remoteHorizon {
            return nil
        }

        let todayDay = DateEpochConverter.epochDay(forMillis: todayMillis, calendar: calendar)
        let appliedStamp = max(nowMillis, max(localTask.updatedAt + 1, remoteEvent.remoteUpdatedMillis))

        if remoteEvent.isAllDay {
            guard let startDay = parseYmdToEpochDay(remoteEvent.startDateYmd, calendar: calendar),
                  let endExclusiveDay = parseYmdToEpochDay(remoteEvent.endExclusiveDateYmd, calendar: calendar) else {
                return nil
            }
            let inclusiveEndDay = max(startDay, endExclusiveDay - 1)
            let startDayMillis = DateEpochConverter.startOfDayMillis(
                for: DateEpochConverter.date(fromEpochDay: startDay, calendar: calendar),
                calendar: calendar
            )

            if remoteEvent.kind == "DEADLINE" && localTask.whenDate == nil {
                guard localTask.deadline != startDayMillis else { return nil }
                return GoogleCalendarTaskPullUpdate(
                    taskId: localTask.id,
                    nextScheduleState: localTask.scheduleState,
                    nextWhenMillis: nil,
                    nextDeadlineMillis: startDayMillis,
                    nextScheduledStartMinutes: nil,
                    nextDurationMinutes: localTask.durationMinutes,
                    appliedAtMillis: appliedStamp
                )
            }

            let nextSchedule: ScheduleState
            if startDay <= todayDay {
                nextSchedule = (localTask.scheduleState == .thisEvening && startDay == todayDay) ? .thisEvening : .today
            } else {
                nextSchedule = .upcoming
            }

            let nextDeadline: Int64?
            if inclusiveEndDay > startDay {
                nextDeadline = DateEpochConverter.startOfDayMillis(
                    for: DateEpochConverter.date(fromEpochDay: inclusiveEndDay, calendar: calendar),
                    calendar: calendar
                )
            } else {
                nextDeadline = WhenScheduleResolver.reconcileDeadlineOnWhenChange(
                    oldWhenMillis: localTask.whenDate,
                    oldDeadlineMillis: localTask.deadline,
                    newWhenMillis: startDayMillis,
                    mode: whenEndDateMode,
                    calendar: calendar
                )
            }

            return GoogleCalendarTaskPullUpdate(
                taskId: localTask.id,
                nextScheduleState: nextSchedule,
                nextWhenMillis: startDayMillis,
                nextDeadlineMillis: nextDeadline,
                nextScheduledStartMinutes: nil,
                nextDurationMinutes: localTask.durationMinutes,
                appliedAtMillis: appliedStamp
            )
        } else {
            guard let startMs = remoteEvent.startEpochMillis,
                  let endMs = remoteEvent.endEpochMillis else {
                return nil
            }
            let startDate = DateEpochConverter.date(fromMillis: startMs)
            let startDay = DateEpochConverter.epochDay(for: startDate, calendar: calendar)
            let startDayMillis = DateEpochConverter.startOfDayMillis(
                for: DateEpochConverter.date(fromEpochDay: startDay, calendar: calendar),
                calendar: calendar
            )
            let comps = calendar.dateComponents([.hour, .minute], from: startDate)
            let nextStartMins = min(1439, max(0, (comps.hour ?? 0) * 60 + (comps.minute ?? 0)))
            let nextDurationMins = min(720, max(5, Int((max(startMs, endMs) - startMs) / 60_000)))

            let nextSchedule: ScheduleState
            if startDay <= todayDay {
                nextSchedule = (localTask.scheduleState == .thisEvening && startDay == todayDay) ? .thisEvening : .today
            } else {
                nextSchedule = .upcoming
            }

            let nextDeadline = WhenScheduleResolver.reconcileDeadlineOnWhenChange(
                oldWhenMillis: localTask.whenDate,
                oldDeadlineMillis: localTask.deadline,
                newWhenMillis: startDayMillis,
                mode: whenEndDateMode,
                calendar: calendar
            )

            return GoogleCalendarTaskPullUpdate(
                taskId: localTask.id,
                nextScheduleState: nextSchedule,
                nextWhenMillis: startDayMillis,
                nextDeadlineMillis: nextDeadline,
                nextScheduledStartMinutes: nextStartMins,
                nextDurationMinutes: nextDurationMins,
                appliedAtMillis: appliedStamp
            )
        }
    }

    // MARK: - Persistence (UserDefaults + Keychain)

    public static func loadLocalConfig(defaults: UserDefaults = .standard) -> GoogleCalendarConfigEnvelope {
        var env: GoogleCalendarConfigEnvelope
        if let data = defaults.data(forKey: defaultsEnvelopeKey),
           let decoded = try? JSONDecoder().decode(GoogleCalendarConfigEnvelope.self, from: data) {
            env = decoded
        } else {
            env = GoogleCalendarConfigEnvelope()
        }
        if let kcRefresh = KeychainStore.loadString(account: keychainRefreshAccount), !kcRefresh.isEmpty {
            env.refreshToken = kcRefresh
        }
        if let kcSecret = KeychainStore.loadString(account: keychainSecretAccount), !kcSecret.isEmpty {
            env.clientSecret = kcSecret
        }
        return env
    }

    public static func saveLocalConfig(_ config: GoogleCalendarConfigEnvelope, defaults: UserDefaults = .standard) {
        if config.refreshToken.isEmpty {
            KeychainStore.delete(account: keychainRefreshAccount)
        } else {
            KeychainStore.saveString(config.refreshToken, account: keychainRefreshAccount)
        }
        if config.clientSecret.isEmpty {
            KeychainStore.delete(account: keychainSecretAccount)
        } else {
            KeychainStore.saveString(config.clientSecret, account: keychainSecretAccount)
        }
        var redacted = config
        redacted.refreshToken = ""
        redacted.clientSecret = ""
        if let data = try? JSONEncoder().encode(redacted) {
            defaults.set(data, forKey: defaultsEnvelopeKey)
        }
    }

    public func invalidateAccessToken() {
        cachedAccessToken = nil
        accessTokenExpiresAtMillis = 0
    }

    // MARK: - OAuth 2.0 PKCE Flow

    public func authorizeInteractively(
        clientId rawClientId: String = GoogleTasksService.builtInClientId,
        clientSecret rawClientSecret: String = ""
    ) async throws -> (refreshToken: String, accessToken: String, email: String) {
        let trimmedId = rawClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientId = trimmedId.isEmpty ? GoogleTasksService.builtInClientId : trimmedId
        let clientSecret = rawClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        let pkce = GoogleTasksService.generatePKCEPair()
        var stateBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, stateBytes.count, &stateBytes)
        let expectedState = GoogleTasksService.base64URLEncode(Data(stateBytes))

        let authCode: String
        let redirectURI: String

        if clientSecret.isEmpty, let customScheme = GoogleTasksService.reverseDNSClientScheme(for: clientId) {
            redirectURI = "\(customScheme):/oauth2redirect"
            let authURL = try Self.buildAuthorizationURL(
                clientId: clientId,
                redirectURI: redirectURI,
                state: expectedState,
                codeChallenge: pkce.challenge
            )
            authCode = try await Self.performCustomSchemeWebAuth(
                authURL: authURL,
                callbackScheme: customScheme,
                expectedState: expectedState
            )
        } else {
            let (code, usedRedirect) = try await Self.performLoopbackBrowserAuth(
                clientId: clientId,
                state: expectedState,
                codeChallenge: pkce.challenge
            )
            authCode = code
            redirectURI = usedRedirect
        }

        let tokenResp = try await exchangeCodeForTokens(
            code: authCode,
            clientId: clientId,
            clientSecret: clientSecret,
            redirectURI: redirectURI,
            codeVerifier: pkce.verifier
        )

        self.cachedAccessToken = tokenResp.accessToken
        self.accessTokenExpiresAtMillis = Int64(Date().timeIntervalSince1970 * 1000) + Int64(max(60, tokenResp.expiresIn - 60)) * 1000
        let email = (try? await fetchUserEmail(accessToken: tokenResp.accessToken)) ?? ""
        return (tokenResp.refreshToken, tokenResp.accessToken, email)
    }

    private static func buildAuthorizationURL(
        clientId: String,
        redirectURI: String,
        state: String,
        codeChallenge: String
    ) throws -> URL {
        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: oauthScope),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = comps.url else {
            throw GoogleCalendarError.authorizationFailed("Failed to construct Google Calendar OAuth URL.")
        }
        return url
    }

    @MainActor
    private static func performCustomSchemeWebAuth(
        authURL: URL,
        callbackScheme: String,
        expectedState: String
    ) async throws -> String {
        let callbackURL: URL = try await withCheckedThrowingContinuation { cont in
            let webSession = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: callbackScheme
            ) { url, err in
                Task { @MainActor in
                    GoogleCalendarWebAuthAnchorProvider.shared.activeSession = nil
                }
                if let err = err as? ASWebAuthenticationSessionError,
                   err.code == .canceledLogin {
                    cont.resume(throwing: GoogleCalendarError.authorizationCancelled)
                    return
                }
                if let err {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed(err.localizedDescription))
                    return
                }
                guard let url else {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("Missing OAuth callback URL."))
                    return
                }
                cont.resume(returning: url)
            }
            webSession.presentationContextProvider = GoogleCalendarWebAuthAnchorProvider.shared
            webSession.prefersEphemeralWebBrowserSession = false
            GoogleCalendarWebAuthAnchorProvider.shared.activeSession = webSession
            if !webSession.start() {
                GoogleCalendarWebAuthAnchorProvider.shared.activeSession = nil
                cont.resume(throwing: GoogleCalendarError.authorizationFailed("Could not start authentication session."))
            }
        }
        let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        if let errMsg = comps?.queryItems?.first(where: { $0.name == "error" })?.value {
            throw GoogleCalendarError.authorizationFailed("Google OAuth error: \(errMsg)")
        }
        let returnedState = comps?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
        guard returnedState == expectedState else {
            throw GoogleCalendarError.authorizationFailed("OAuth state mismatch.")
        }
        guard let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GoogleCalendarError.authorizationFailed("Missing authorization code in callback.")
        }
        return code
    }

    private static func performLoopbackBrowserAuth(
        clientId: String,
        state: String,
        codeChallenge: String
    ) async throws -> (code: String, redirectURI: String) {
        let serverFD = socket(AF_INET, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            throw GoogleCalendarError.authorizationFailed("Could not open local loopback socket.")
        }
        var reuse: Int32 = 1
        setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(0)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(serverFD, 4) == 0 else {
            Darwin.close(serverFD)
            throw GoogleCalendarError.authorizationFailed("Could not bind local loopback OAuth port.")
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(serverFD, $0, &addrLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        let redirectURI = "http://127.0.0.1:\(port)/callback"
        let authURL = try buildAuthorizationURL(
            clientId: clientId,
            redirectURI: redirectURI,
            state: state,
            codeChallenge: codeChallenge
        )

        await MainActor.run {
            #if canImport(AppKit)
            _ = NSWorkspace.shared.open(authURL)
            #elseif canImport(UIKit)
            UIApplication.shared.open(authURL)
            #endif
        }

        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { Darwin.close(serverFD) }
                var pfd = pollfd(fd: serverFD, events: Int16(POLLIN), revents: 0)
                let ready = Darwin.poll(&pfd, 1, 180_000)
                guard ready > 0 else {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("Timed out waiting for Google sign-in."))
                    return
                }
                let clientFD = Darwin.accept(serverFD, nil, nil)
                guard clientFD >= 0 else {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("Failed to accept OAuth callback."))
                    return
                }
                defer { Darwin.close(clientFD) }

                var buffer = [UInt8](repeating: 0, count: 8192)
                let bytesRead = Darwin.read(clientFD, &buffer, buffer.count - 1)
                guard bytesRead > 0 else {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("Empty OAuth callback request."))
                    return
                }
                let requestText = String(decoding: buffer.prefix(bytesRead), as: UTF8.self)
                let firstLine = requestText.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
                let rawPath = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"

                let comps = URLComponents(string: "http://127.0.0.1\(rawPath)")
                let errParam = comps?.queryItems?.first(where: { $0.name == "error" })?.value
                let stateParam = comps?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
                let codeParam = comps?.queryItems?.first(where: { $0.name == "code" })?.value ?? ""

                let isSuccess = (errParam == nil && stateParam == state && !codeParam.isEmpty)
                let htmlBody = isSuccess
                    ? "<html><head><meta charset='utf-8'><title>Thingsbook</title></head><body style='font-family:-apple-system,sans-serif;text-align:center;padding:60px;'><h2>✅ Google Calendar connected to Thingsbook</h2><p>You can close this browser tab and return to Thingsbook.</p><script>setTimeout(()=>window.close(),1200);</script></body></html>"
                    : "<html><head><meta charset='utf-8'><title>Thingsbook</title></head><body style='font-family:-apple-system,sans-serif;text-align:center;padding:60px;'><h2>⚠️ Google Calendar authorization failed</h2><p>Please return to Thingsbook and try again.</p></body></html>"
                let httpResp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(htmlBody.utf8.count)\r\nConnection: close\r\n\r\n\(htmlBody)"
                _ = httpResp.withCString { ptr in
                    Darwin.write(clientFD, ptr, strlen(ptr))
                }

                if let errParam {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("Google OAuth error: \(errParam)"))
                } else if stateParam != state {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("OAuth state mismatch."))
                } else if codeParam.isEmpty {
                    cont.resume(throwing: GoogleCalendarError.authorizationFailed("Missing authorization code."))
                } else {
                    cont.resume(returning: (codeParam, redirectURI))
                }
            }
        }
    }

    private func exchangeCodeForTokens(
        code: String,
        clientId: String,
        clientSecret: String,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> (accessToken: String, refreshToken: String, expiresIn: Int) {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code_verifier", value: codeVerifier)
        ]
        if !clientSecret.isEmpty {
            items.append(URLQueryItem(name: "client_secret", value: clientSecret))
        }
        var form = URLComponents()
        form.queryItems = items
        req.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        let (data, res) = try await session.data(for: req)
        let codeStatus = (res as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(codeStatus),
              let access = obj["access_token"] as? String, !access.isEmpty else {
            let desc = (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? "HTTP \(codeStatus)"
            throw GoogleCalendarError.tokenExchangeFailed(desc)
        }
        let refresh = (obj["refresh_token"] as? String) ?? ""
        guard !refresh.isEmpty else {
            throw GoogleCalendarError.tokenExchangeFailed("Google did not return a refresh_token. Please try connecting again.")
        }
        let expires = (obj["expires_in"] as? Int) ?? 3600
        return (access, refresh, expires)
    }

    private func validAccessToken(for config: GoogleCalendarConfigEnvelope) async throws -> String {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if let token = cachedAccessToken, !token.isEmpty, now < accessTokenExpiresAtMillis {
            return token
        }
        let cleanRefresh = config.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanClientId = config.effectiveClientId
        guard !cleanRefresh.isEmpty, !cleanClientId.isEmpty else {
            throw GoogleCalendarError.tokenExchangeFailed("Google Calendar is not connected.")
        }

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: cleanClientId),
            URLQueryItem(name: "refresh_token", value: cleanRefresh),
            URLQueryItem(name: "grant_type", value: "refresh_token")
        ]
        if !config.clientSecret.isEmpty {
            items.append(URLQueryItem(name: "client_secret", value: config.clientSecret))
        }
        var form = URLComponents()
        form.queryItems = items
        req.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        let (data, res) = try await session.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status),
              let access = obj["access_token"] as? String, !access.isEmpty else {
            let desc = (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? "HTTP \(status)"
            throw GoogleCalendarError.tokenExchangeFailed(desc)
        }
        let expires = (obj["expires_in"] as? Int) ?? 3600
        cachedAccessToken = access
        accessTokenExpiresAtMillis = now + Int64(max(60, expires - 60)) * 1000
        return access
    }

    private func fetchUserEmail(accessToken: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, res) = try await session.data(for: req)
        guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = obj["email"] as? String else {
            return ""
        }
        return email
    }

    // MARK: - Calendar Provisioning & 2-Way REST Sync

    private static func encodePathSegment(_ raw: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#[]@!$&'()*+,;=")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    public func ensureThingsbookCalendar(config: GoogleCalendarConfigEnvelope) async throws -> String {
        let token = try await validAccessToken(for: config)
        let existingId = config.calendarId.trimmingCharacters(in: .whitespacesAndNewlines)

        if !existingId.isEmpty {
            let encodedId = Self.encodePathSegment(existingId)
            if let checkURL = URL(string: "https://www.googleapis.com/calendar/v3/calendars/\(encodedId)") {
                var checkReq = URLRequest(url: checkURL)
                checkReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let (data, res) = try await session.data(for: checkReq)
                let code = (res as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let id = obj["id"] as? String, !id.isEmpty {
                    return id
                }
                if code != 404 && code != 410 {
                    let msg = Self.extractApiErrorMessage(from: data) ?? "HTTP \(code)"
                    throw GoogleCalendarError.apiError(code, msg)
                }
            }
        }

        // Create dedicated secondary "Thingsbook" calendar
        var createReq = URLRequest(url: URL(string: "https://www.googleapis.com/calendar/v3/calendars")!)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "summary": Self.managedCalendarName,
            "description": "Tasks, multi-day spans, deadlines, and timeblocks synced with Thingsbook.",
            "timeZone": TimeZone.current.identifier
        ]
        createReq.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, res) = try await session.data(for: createReq)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newCalId = obj["id"] as? String, !newCalId.isEmpty else {
            let msg = Self.extractApiErrorMessage(from: data) ?? "HTTP \(status)"
            throw GoogleCalendarError.apiError(status, msg)
        }
        return newCalId
    }

    public func syncTwoWay(
        tasks: [TaskItem],
        config: GoogleCalendarConfigEnvelope,
        whenEndDateMode: WhenEndDateMode,
        calendar: Calendar = .current
    ) async throws -> GoogleCalendarSyncSummary {
        let resolvedCalendarId = try await ensureThingsbookCalendar(config: config)
        var workingConfig = config
        workingConfig.calendarId = resolvedCalendarId
        let token = try await validAccessToken(for: workingConfig)

        let remoteEvents = try await listManagedEvents(calendarId: resolvedCalendarId, accessToken: token)
        let remoteByEventId = Dictionary(remoteEvents.map { ($0.eventId, $0) }, uniquingKeysWith: { first, _ in first })
        var remoteByTaskId: [String: GoogleCalendarRemoteEvent] = [:]
        for rev in remoteEvents {
            if let tid = rev.taskId, !tid.isEmpty {
                remoteByTaskId[tid] = rev
            }
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let todayMs = DateEpochConverter.startOfDayMillis(for: Date(), calendar: calendar)

        // 1. Evaluate 2-way pull updates from Google Calendar
        var pulledUpdates: [GoogleCalendarTaskPullUpdate] = []
        var effectiveTasks: [TaskItem] = []
        effectiveTasks.reserveCapacity(tasks.count)

        for var task in tasks {
            if let rev = remoteByTaskId[task.id] ?? remoteByEventId[Self.deterministicEventId(forTaskId: task.id)],
               let pull = Self.computePullUpdateIfChangedInCalendar(
                   remoteEvent: rev,
                   localTask: task,
                   config: workingConfig,
                   whenEndDateMode: whenEndDateMode,
                   todayMillis: todayMs,
                   nowMillis: nowMs,
                   calendar: calendar
               ) {
                pulledUpdates.append(pull)
                task.scheduleState = pull.nextScheduleState
                task.whenDate = pull.nextWhenMillis
                task.deadline = pull.nextDeadlineMillis
                task.scheduledStartMinutes = pull.nextScheduledStartMinutes
                task.durationMinutes = pull.nextDurationMinutes
                task.updatedAt = pull.appliedAtMillis
            }
            effectiveTasks.append(task)
        }

        // 2. Compute desired events & push deltas
        var desiredByEventId: [String: GoogleCalendarDesiredEvent] = [:]
        for task in effectiveTasks {
            if let desired = Self.buildDesiredEventPayload(
                for: task,
                config: workingConfig,
                todayMillis: todayMs,
                calendar: calendar
            ) {
                desiredByEventId[desired.eventId] = desired
            }
        }

        var pushedCount = 0
        for (_, desired) in desiredByEventId {
            let existingRemote = remoteByEventId[desired.eventId]
            let needsUpsert: Bool
            if let existingRemote {
                needsUpsert = existingRemote.status.lowercased() == "cancelled" ||
                    existingRemote.syncSignature != desired.syncSignature ||
                    existingRemote.pushedFingerprint != desired.scheduleFingerprint
            } else {
                needsUpsert = true
            }

            if needsUpsert {
                try await upsertEvent(
                    desired,
                    calendarId: resolvedCalendarId,
                    accessToken: token,
                    existsRemotely: existingRemote != nil
                )
                pushedCount += 1
            }
        }

        // 3. Delete stale/completed/unscheduled events no longer in desired set
        var deletedCount = 0
        for rev in remoteEvents {
            guard rev.status.lowercased() != "cancelled" else { continue }
            let isManaged = (rev.taskId != nil) || rev.eventId.hasPrefix("tb")
            if isManaged && desiredByEventId[rev.eventId] == nil {
                try? await deleteEvent(eventId: rev.eventId, calendarId: resolvedCalendarId, accessToken: token)
                deletedCount += 1
            }
        }

        return GoogleCalendarSyncSummary(
            calendarId: resolvedCalendarId,
            pushedCount: pushedCount,
            deletedCount: deletedCount,
            pulledUpdates: pulledUpdates
        )
    }

    private func listManagedEvents(calendarId: String, accessToken: String) async throws -> [GoogleCalendarRemoteEvent] {
        let encodedCalId = Self.encodePathSegment(calendarId)
        var allEvents: [GoogleCalendarRemoteEvent] = []
        var nextPageToken: String? = nil
        var pageGuard = 0

        repeat {
            var comps = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/\(encodedCalId)/events")!
            var query: [URLQueryItem] = [
                URLQueryItem(name: "maxResults", value: "2500"),
                URLQueryItem(name: "singleEvents", value: "false"),
                URLQueryItem(name: "showDeleted", value: "false")
            ]
            if let nextPageToken, !nextPageToken.isEmpty {
                query.append(URLQueryItem(name: "pageToken", value: nextPageToken))
            }
            comps.queryItems = query
            guard let url = comps.url else { break }

            var req = URLRequest(url: url)
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            let (data, res) = try await session.data(for: req)
            let status = (res as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                let msg = Self.extractApiErrorMessage(from: data) ?? "HTTP \(status)"
                throw GoogleCalendarError.apiError(status, msg)
            }

            let items = (obj["items"] as? [[String: Any]]) ?? []
            for item in items {
                if let parsed = Self.parseRemoteEvent(item) {
                    allEvents.append(parsed)
                }
            }
            nextPageToken = obj["nextPageToken"] as? String
            pageGuard += 1
        } while nextPageToken != nil && !(nextPageToken?.isEmpty ?? true) && pageGuard < 5

        return allEvents
    }

    private func upsertEvent(
        _ desired: GoogleCalendarDesiredEvent,
        calendarId: String,
        accessToken: String,
        existsRemotely: Bool
    ) async throws {
        let encodedCalId = Self.encodePathSegment(calendarId)
        let bodyData = try JSONSerialization.data(withJSONObject: Self.serializeEventBody(desired, includeId: !existsRemotely))

        if !existsRemotely {
            var postReq = URLRequest(url: URL(string: "https://www.googleapis.com/calendar/v3/calendars/\(encodedCalId)/events")!)
            postReq.httpMethod = "POST"
            postReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            postReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            postReq.httpBody = bodyData
            let (data, res) = try await session.data(for: postReq)
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                return
            }
            // 409 Conflict -> event ID already exists (including soft-cancelled in Google Calendar); PUT updates & un-cancels it
            if code != 409 {
                let msg = Self.extractApiErrorMessage(from: data) ?? "HTTP \(code)"
                throw GoogleCalendarError.apiError(code, msg)
            }
        }

        let encodedEvId = Self.encodePathSegment(desired.eventId)
        var putReq = URLRequest(url: URL(string: "https://www.googleapis.com/calendar/v3/calendars/\(encodedCalId)/events/\(encodedEvId)")!)
        putReq.httpMethod = "PUT"
        putReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        putReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        putReq.httpBody = try JSONSerialization.data(withJSONObject: Self.serializeEventBody(desired, includeId: false))
        let (putData, putRes) = try await session.data(for: putReq)
        let putCode = (putRes as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(putCode) else {
            let msg = Self.extractApiErrorMessage(from: putData) ?? "HTTP \(putCode)"
            throw GoogleCalendarError.apiError(putCode, msg)
        }
    }

    private func deleteEvent(eventId: String, calendarId: String, accessToken: String) async throws {
        let encodedCalId = Self.encodePathSegment(calendarId)
        let encodedEvId = Self.encodePathSegment(eventId)
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/calendar/v3/calendars/\(encodedCalId)/events/\(encodedEvId)")!)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (_, res) = try await session.data(for: req)
        let code = (res as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) && code != 404 && code != 410 {
            throw GoogleCalendarError.apiError(code, "Delete event failed (\(code))")
        }
    }

    private static func serializeEventBody(_ desired: GoogleCalendarDesiredEvent, includeId: Bool) -> [String: Any] {
        var startObj: [String: Any] = [:]
        var endObj: [String: Any] = [:]

        if desired.isAllDay {
            startObj["date"] = desired.startDateYmd ?? "1970-01-01"
            endObj["date"] = desired.endExclusiveDateYmd ?? "1970-01-02"
        } else {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            iso.timeZone = TimeZone(identifier: desired.timeZoneIdentifier) ?? .current
            let startDate = DateEpochConverter.date(fromMillis: desired.startEpochMillis ?? 0)
            let endDate = DateEpochConverter.date(fromMillis: desired.endEpochMillis ?? 0)
            startObj["dateTime"] = iso.string(from: startDate)
            startObj["timeZone"] = desired.timeZoneIdentifier
            endObj["dateTime"] = iso.string(from: endDate)
            endObj["timeZone"] = desired.timeZoneIdentifier
        }

        var body: [String: Any] = [
            "status": "confirmed",
            "summary": desired.summary,
            "description": desired.descriptionText,
            "start": startObj,
            "end": endObj,
            "extendedProperties": [
                "private": [
                    "thingsbookTaskId": desired.taskId,
                    "thingsbookKind": desired.kind,
                    "thingsbookFp": desired.scheduleFingerprint,
                    "thingsbookSyncSig": desired.syncSignature,
                    "thingsbookUpdatedAt": "\(desired.taskUpdatedAt)"
                ]
            ]
        ]
        if includeId {
            body["id"] = desired.eventId
        }
        return body
    }

    public static func parseRemoteEvent(_ raw: [String: Any]) -> GoogleCalendarRemoteEvent? {
        guard let eventId = raw["id"] as? String, !eventId.isEmpty else { return nil }
        let status = (raw["status"] as? String) ?? "confirmed"
        let summary = (raw["summary"] as? String) ?? ""
        let startDict = (raw["start"] as? [String: Any]) ?? [:]
        let endDict = (raw["end"] as? [String: Any]) ?? [:]

        let startDateYmd = startDict["date"] as? String
        let endDateYmd = endDict["date"] as? String
        let isAllDay = startDateYmd != nil

        let startDateTimeStr = startDict["dateTime"] as? String
        let endDateTimeStr = endDict["dateTime"] as? String
        let startMs = startDateTimeStr.flatMap { parseRfc3339Millis($0) }
        let endMs = endDateTimeStr.flatMap { parseRfc3339Millis($0) }

        let ext = (raw["extendedProperties"] as? [String: Any]) ?? [:]
        let priv = (ext["private"] as? [String: Any]) ?? [:]
        let taskId = (priv["thingsbookTaskId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = (priv["thingsbookKind"] as? String) ?? (isAllDay ? "ALLDAY" : "TIMED")
        let pushedFp = (priv["thingsbookFp"] as? String) ?? ""
        let syncSig = (priv["thingsbookSyncSig"] as? String) ?? ""
        let pushedUpdated = Int64((priv["thingsbookUpdatedAt"] as? String) ?? "") ?? 0
        let remoteUpdated = (raw["updated"] as? String).flatMap { parseRfc3339Millis($0) } ?? 0

        return GoogleCalendarRemoteEvent(
            eventId: eventId,
            status: status,
            taskId: (taskId?.isEmpty == true) ? nil : taskId,
            kind: kind,
            summary: summary,
            isAllDay: isAllDay,
            startDateYmd: startDateYmd,
            endExclusiveDateYmd: endDateYmd,
            startEpochMillis: startMs,
            endEpochMillis: endMs,
            pushedFingerprint: pushedFp,
            syncSignature: syncSig,
            pushedTaskUpdatedAt: pushedUpdated,
            remoteUpdatedMillis: remoteUpdated
        )
    }

    public static func parseRfc3339Millis(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: trimmed) {
            return Int64(d.timeIntervalSince1970 * 1000.0)
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: trimmed) {
            return Int64(d.timeIntervalSince1970 * 1000.0)
        }
        return nil
    }

    private static func extractApiErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String, !msg.isEmpty {
            return msg
        }
        if let desc = obj["error_description"] as? String, !desc.isEmpty {
            return desc
        }
        return nil
    }
}
