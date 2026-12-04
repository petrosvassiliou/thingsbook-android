#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import AuthenticationServices
import CryptoKit
import Darwin
import Foundation

public enum GoogleTasksPostImportAction: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case complete = "COMPLETE"
    case delete = "DELETE"
    case keepOpen = "KEEP_OPEN"

    public var id: String { rawValue }
}

public struct GoogleTaskListInfo: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct GoogleTaskLinkInfo: Codable, Equatable, Hashable, Sendable {
    public var type: String
    public var description: String
    public var link: String

    public init(type: String = "", description: String = "", link: String) {
        self.type = type
        self.description = description
        self.link = link
    }
}

public struct GoogleTaskCandidate: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var taskListId: String
    public var title: String
    public var notes: String
    public var dueEpochMillis: Int64?
    public var subtaskTitles: [String]
    public var subtaskIds: [String]
    public var links: [GoogleTaskLinkInfo]
    public var position: String
    public var updatedAtRaw: String

    public init(
        id: String,
        taskListId: String,
        title: String,
        notes: String = "",
        dueEpochMillis: Int64? = nil,
        subtaskTitles: [String] = [],
        subtaskIds: [String] = [],
        links: [GoogleTaskLinkInfo] = [],
        position: String = "",
        updatedAtRaw: String = ""
    ) {
        self.id = id
        self.taskListId = taskListId
        self.title = title
        self.notes = notes
        self.dueEpochMillis = dueEpochMillis
        self.subtaskTitles = subtaskTitles
        self.subtaskIds = subtaskIds
        self.links = links
        self.position = position
        self.updatedAtRaw = updatedAtRaw
    }

    public var hasEmailLink: Bool {
        links.contains {
            $0.type.lowercased() == "email" || $0.link.lowercased().contains("mail.google.com")
        }
    }

    public var composedMarkdownNotes: String {
        var sections: [String] = []
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty {
            sections.append(trimmedNotes)
        }
        let formattedLinks = links.compactMap { item -> String? in
            let url = item.link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { return nil }
            let desc = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
            let isMail = item.type.lowercased() == "email" || url.lowercased().contains("mail.google.com")
            let label = desc.isEmpty ? (isMail ? "Gmail" : url) : desc
            let prefix = isMail ? "✉️ " : "🔗 "
            return "[\(prefix)\(label)](\(url))"
        }
        if !formattedLinks.isEmpty {
            sections.append(formattedLinks.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }
}

public struct GoogleTasksConfigEnvelope: Codable, Equatable, Sendable {
    public var clientId: String
    public var clientSecret: String
    public var refreshToken: String
    public var accountEmail: String
    public var selectedListId: String
    public var selectedListTitle: String
    public var autoImportToInbox: Bool
    public var postImportAction: GoogleTasksPostImportAction
    public var importedTaskIds: [String]
    public var dismissedTaskIds: [String]
    public var updatedAt: Int64

    public init(
        clientId: String = GoogleTasksService.builtInClientId,
        clientSecret: String = "",
        refreshToken: String = "",
        accountEmail: String = "",
        selectedListId: String = "@default",
        selectedListTitle: String = "",
        autoImportToInbox: Bool = false,
        postImportAction: GoogleTasksPostImportAction = .complete,
        importedTaskIds: [String] = [],
        dismissedTaskIds: [String] = [],
        updatedAt: Int64 = 0
    ) {
        let trimmedClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientId = trimmedClientId.isEmpty ? GoogleTasksService.builtInClientId : trimmedClientId
        self.clientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.refreshToken = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountEmail = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanListId = selectedListId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.selectedListId = cleanListId.isEmpty ? "@default" : cleanListId
        self.selectedListTitle = selectedListTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.autoImportToInbox = autoImportToInbox
        self.postImportAction = postImportAction
        self.importedTaskIds = Self.capDeduplicated(importedTaskIds, limit: 2_000)
        self.dismissedTaskIds = Self.capDeduplicated(dismissedTaskIds, limit: 1_000)
        self.updatedAt = updatedAt
    }

    public var effectiveClientId: String {
        let clean = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? GoogleTasksService.builtInClientId : clean
    }

    public var isConnected: Bool {
        !refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func capDeduplicated(_ ids: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        var reversedUnique: [String] = []
        for id in ids.reversed() {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            reversedUnique.append(trimmed)
            if reversedUnique.count >= limit { break }
        }
        return reversedUnique.reversed()
    }

    public func merged(with remote: GoogleTasksConfigEnvelope) -> GoogleTasksConfigEnvelope {
        let unionImported = Self.capDeduplicated(importedTaskIds + remote.importedTaskIds, limit: 2_000)
        let unionDismissed = Self.capDeduplicated(dismissedTaskIds + remote.dismissedTaskIds, limit: 1_000)
        let winner = remote.updatedAt > self.updatedAt ? remote : self
        var merged = winner
        merged.importedTaskIds = unionImported
        merged.dismissedTaskIds = unionDismissed
        return merged
    }
}

public enum GoogleTasksError: LocalizedError {
    case missingClientId
    case invalidClientId(String)
    case authorizationCancelled
    case authorizationFailed(String)
    case tokenExchangeFailed(String)
    case apiError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingClientId:
            return "Missing OAuth 2.0 Client ID."
        case .invalidClientId(let msg):
            return msg
        case .authorizationCancelled:
            return "Google authorization was cancelled."
        case .authorizationFailed(let msg):
            return msg
        case .tokenExchangeFailed(let msg):
            return msg
        case .apiError(let code, let msg):
            return "Google Tasks API error (\(code)): \(msg)"
        }
    }
}

@MainActor
private final class WebAuthPresentationAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebAuthPresentationAnchorProvider()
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

public actor GoogleTasksService {
    public static let shared = GoogleTasksService()
    public static let builtInClientId = "116792699915-lml3ku71k6trif91v2joccbct0see2s0.apps.googleusercontent.com"
    public static let builtInCallbackScheme = "com.googleusercontent.apps.116792699915-lml3ku71k6trif91v2joccbct0see2s0"

    private static let defaultsEnvelopeKey = "thingsbook_macos_google_tasks_config_v1"
    private static let keychainRefreshAccount = "google_tasks_refresh_token_v1"
    private static let keychainSecretAccount = "google_tasks_client_secret_v1"

    private let session: URLSession
    private var cachedAccessToken: String?
    private var accessTokenExpiresAtMillis: Int64 = 0

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Persistence (UserDefaults + Keychain)

    public static func loadLocalConfig(defaults: UserDefaults = .standard) -> GoogleTasksConfigEnvelope {
        var env: GoogleTasksConfigEnvelope
        if let data = defaults.data(forKey: defaultsEnvelopeKey),
           let decoded = try? JSONDecoder().decode(GoogleTasksConfigEnvelope.self, from: data) {
            env = decoded
        } else {
            env = GoogleTasksConfigEnvelope()
        }
        if let kcRefresh = KeychainStore.loadString(account: keychainRefreshAccount), !kcRefresh.isEmpty {
            env.refreshToken = kcRefresh
        }
        if let kcSecret = KeychainStore.loadString(account: keychainSecretAccount), !kcSecret.isEmpty {
            env.clientSecret = kcSecret
        }
        return env
    }

    public static func saveLocalConfig(_ config: GoogleTasksConfigEnvelope, defaults: UserDefaults = .standard) {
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

    // MARK: - PKCE & OAuth 2.0 Helpers

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func generatePKCEPair() -> (verifier: String, challenge: String) {
        var randomBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        let verifier = base64URLEncode(Data(randomBytes))
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URLEncode(Data(digest))
        return (verifier, challenge)
    }

    public static func reverseDNSClientScheme(for clientId: String) -> String? {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard trimmed.lowercased().hasSuffix(suffix) else { return nil }
        let prefix = String(trimmed.dropLast(suffix.count))
        guard !prefix.isEmpty, !prefix.contains("/") else { return nil }
        return "com.googleusercontent.apps.\(prefix)"
    }

    public func authorizeInteractively(
        clientId rawClientId: String = GoogleTasksService.builtInClientId,
        clientSecret rawClientSecret: String = ""
    ) async throws -> (refreshToken: String, accessToken: String, email: String) {
        let trimmedId = rawClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientId = trimmedId.isEmpty ? Self.builtInClientId : trimmedId
        let clientSecret = rawClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        let pkce = Self.generatePKCEPair()
        var stateBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, stateBytes.count, &stateBytes)
        let expectedState = Self.base64URLEncode(Data(stateBytes))

        let authCode: String
        let redirectURI: String

        // If clientSecret is empty and clientId is a valid *.apps.googleusercontent.com ID,
        // use iOS custom URL scheme via ASWebAuthenticationSession; otherwise use RFC 8252 127.0.0.1 loopback.
        if clientSecret.isEmpty, let customScheme = Self.reverseDNSClientScheme(for: clientId) {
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
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/tasks https://www.googleapis.com/auth/userinfo.email"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = comps.url else {
            throw GoogleTasksError.invalidClientId("Failed to construct Google OAuth URL.")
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
                    WebAuthPresentationAnchorProvider.shared.activeSession = nil
                }
                if let err = err as? ASWebAuthenticationSessionError,
                   err.code == .canceledLogin {
                    cont.resume(throwing: GoogleTasksError.authorizationCancelled)
                    return
                }
                if let err {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed(err.localizedDescription))
                    return
                }
                guard let url else {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("Missing OAuth callback URL."))
                    return
                }
                cont.resume(returning: url)
            }
            webSession.presentationContextProvider = WebAuthPresentationAnchorProvider.shared
            webSession.prefersEphemeralWebBrowserSession = false
            WebAuthPresentationAnchorProvider.shared.activeSession = webSession
            if !webSession.start() {
                WebAuthPresentationAnchorProvider.shared.activeSession = nil
                cont.resume(throwing: GoogleTasksError.authorizationFailed("Could not start authentication session."))
            }
        }
        let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        if let errMsg = comps?.queryItems?.first(where: { $0.name == "error" })?.value {
            throw GoogleTasksError.authorizationFailed("Google OAuth error: \(errMsg)")
        }
        let returnedState = comps?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
        guard returnedState == expectedState else {
            throw GoogleTasksError.authorizationFailed("OAuth state mismatch.")
        }
        guard let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GoogleTasksError.authorizationFailed("Missing authorization code in callback.")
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
            throw GoogleTasksError.authorizationFailed("Could not open local loopback socket.")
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
            throw GoogleTasksError.authorizationFailed("Could not bind local loopback OAuth port.")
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
                let ready = Darwin.poll(&pfd, 1, 180_000) // 3 minute timeout
                guard ready > 0 else {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("Timed out waiting for Google sign-in in browser."))
                    return
                }

                let clientFD = Darwin.accept(serverFD, nil, nil)
                guard clientFD >= 0 else {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("Failed to accept OAuth browser callback."))
                    return
                }
                defer { Darwin.close(clientFD) }

                var buffer = [UInt8](repeating: 0, count: 8192)
                let bytesRead = Darwin.read(clientFD, &buffer, buffer.count - 1)
                guard bytesRead > 0 else {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("Empty OAuth callback request."))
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
                    ? "<html><head><meta charset='utf-8'><title>Thingsbook</title></head><body style='font-family:-apple-system,sans-serif;text-align:center;padding:60px;'><h2>✅ Google Tasks connected to Thingsbook</h2><p>You can close this browser tab and return to Thingsbook.</p><script>setTimeout(()=>window.close(),1200);</script></body></html>"
                    : "<html><head><meta charset='utf-8'><title>Thingsbook</title></head><body style='font-family:-apple-system,sans-serif;text-align:center;padding:60px;'><h2>⚠️ Google Tasks authorization failed</h2><p>Please return to Thingsbook and try again.</p></body></html>"
                let httpResp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(htmlBody.utf8.count)\r\nConnection: close\r\n\r\n\(htmlBody)"
                _ = httpResp.withCString { ptr in
                    Darwin.write(clientFD, ptr, strlen(ptr))
                }

                if let errParam {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("Google OAuth error: \(errParam)"))
                } else if stateParam != state {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("OAuth state mismatch."))
                } else if codeParam.isEmpty {
                    cont.resume(throwing: GoogleTasksError.authorizationFailed("Missing authorization code."))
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
            throw GoogleTasksError.tokenExchangeFailed(desc)
        }
        let refresh = (obj["refresh_token"] as? String) ?? ""
        guard !refresh.isEmpty else {
            throw GoogleTasksError.tokenExchangeFailed("Google did not return a refresh_token. Please try connecting again.")
        }
        let expires = (obj["expires_in"] as? Int) ?? 3600
        return (access, refresh, expires)
    }

    private func validAccessToken(for config: GoogleTasksConfigEnvelope) async throws -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if let cached = cachedAccessToken, !cached.isEmpty, nowMs < accessTokenExpiresAtMillis {
            return cached
        }
        guard config.isConnected else {
            throw GoogleTasksError.missingClientId
        }

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: config.effectiveClientId),
            URLQueryItem(name: "refresh_token", value: config.refreshToken),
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
            throw GoogleTasksError.tokenExchangeFailed(desc)
        }
        let expires = (obj["expires_in"] as? Int) ?? 3600
        cachedAccessToken = access
        accessTokenExpiresAtMillis = nowMs + Int64(max(60, expires - 60)) * 1000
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

    // MARK: - Google Tasks REST API v1

    public func fetchTaskLists(config: GoogleTasksConfigEnvelope) async throws -> [GoogleTaskListInfo] {
        let token = try await validAccessToken(for: config)
        var req = URLRequest(
            url: URL(string: "https://tasks.googleapis.com/tasks/v1/users/@me/lists?maxResults=100")!,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15
        )
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, res) = try await session.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GoogleTasksError.apiError(status, body)
        }
        return Self.parseTaskListsResponse(data)
    }

    public func fetchPendingCandidates(config: GoogleTasksConfigEnvelope) async throws -> [GoogleTaskCandidate] {
        let token = try await validAccessToken(for: config)
        let listId = config.selectedListId.isEmpty ? "@default" : config.selectedListId
        let encodedList = listId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "@default"

        var allItems: [[String: Any]] = []
        var nextPageToken: String? = nil
        var pagesFetched = 0

        repeat {
            var comps = URLComponents(string: "https://tasks.googleapis.com/tasks/v1/lists/\(encodedList)/tasks")!
            var qItems = [
                URLQueryItem(name: "showCompleted", value: "false"),
                URLQueryItem(name: "showHidden", value: "false"),
                URLQueryItem(name: "maxResults", value: "100")
            ]
            if let pageTok = nextPageToken, !pageTok.isEmpty {
                qItems.append(URLQueryItem(name: "pageToken", value: pageTok))
            }
            comps.queryItems = qItems

            var req = URLRequest(url: comps.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, res) = try await session.data(for: req)
            let status = (res as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw GoogleTasksError.apiError(status, body)
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let items = obj["items"] as? [[String: Any]] {
                    allItems.append(contentsOf: items)
                }
                nextPageToken = obj["nextPageToken"] as? String
            } else {
                nextPageToken = nil
            }
            pagesFetched += 1
        } while nextPageToken != nil && pagesFetched < 3

        let excluded = Set(config.importedTaskIds).union(config.dismissedTaskIds)
        return Self.parseCandidatesFromRawItems(
            allItems,
            taskListId: listId,
            excludedIds: excluded
        )
    }

    public func applyPostImportAction(
        candidate: GoogleTaskCandidate,
        config: GoogleTasksConfigEnvelope
    ) async throws {
        switch config.postImportAction {
        case .keepOpen:
            return
        case .complete:
            let token = try await validAccessToken(for: config)
            let encodedList = candidate.taskListId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "@default"
            for id in ([candidate.id] + candidate.subtaskIds) {
                guard let encodedTask = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let url = URL(string: "https://tasks.googleapis.com/tasks/v1/lists/\(encodedList)/tasks/\(encodedTask)") else {
                    continue
                }
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                req.httpMethod = "PATCH"
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = Data(#"{"status":"completed"}"#.utf8)
                _ = try? await session.data(for: req)
            }
        case .delete:
            let token = try await validAccessToken(for: config)
            let encodedList = candidate.taskListId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "@default"
            if let encodedTask = candidate.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let url = URL(string: "https://tasks.googleapis.com/tasks/v1/lists/\(encodedList)/tasks/\(encodedTask)") {
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                req.httpMethod = "DELETE"
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                _ = try? await session.data(for: req)
            }
        }
    }

    // MARK: - Deterministic Static Parsers (Shared Unit Test Contract)

    public static func parseTaskListsResponse(_ data: Data) -> [GoogleTaskListInfo] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else {
            return []
        }
        return items.compactMap { raw in
            guard let id = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                return nil
            }
            let title = ((raw["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return GoogleTaskListInfo(id: id, title: title.isEmpty ? "Tasks" : title)
        }
    }

    public static func parseGoogleDueDateMillis(_ rawDue: String?, calendar: Calendar = .current) -> Int64? {
        guard let raw = rawDue?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 10 else {
            return nil
        }
        let datePrefix = String(raw.prefix(10))
        let parts = datePrefix.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        guard let localDate = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return nil
        }
        return DateEpochConverter.startOfDayMillis(for: localDate, calendar: calendar)
    }

    public static func parseCandidatesFromTasksResponse(
        _ data: Data,
        taskListId: String = "@default",
        excludedIds: Set<String> = [],
        calendar: Calendar = .current
    ) -> [GoogleTaskCandidate] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else {
            return []
        }
        return parseCandidatesFromRawItems(items, taskListId: taskListId, excludedIds: excludedIds, calendar: calendar)
    }

    public static func parseCandidatesFromRawItems(
        _ items: [[String: Any]],
        taskListId: String = "@default",
        excludedIds: Set<String> = [],
        calendar: Calendar = .current
    ) -> [GoogleTaskCandidate] {
        struct RawNode {
            let id: String
            let parentId: String?
            let title: String
            let notes: String
            let dueMillis: Int64?
            let links: [GoogleTaskLinkInfo]
            let position: String
            let updated: String
        }

        var activeNodes: [RawNode] = []
        for raw in items {
            if (raw["deleted"] as? Bool) == true || (raw["hidden"] as? Bool) == true { continue }
            let status = ((raw["status"] as? String) ?? "needsAction").lowercased()
            if status == "completed" { continue }
            guard let id = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                continue
            }
            let title = ((raw["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = ((raw["notes"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLinks = (raw["links"] as? [[String: Any]]) ?? []
            let links: [GoogleTaskLinkInfo] = rawLinks.compactMap { l in
                guard let href = (l["link"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty else {
                    return nil
                }
                return GoogleTaskLinkInfo(
                    type: (l["type"] as? String) ?? "",
                    description: (l["description"] as? String) ?? "",
                    link: href
                )
            }
            // Skip completely blank placeholder rows that Google Tasks creates on empty Enter
            if title.isEmpty && notes.isEmpty && links.isEmpty { continue }

            let parentRaw = (raw["parent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let parentId = (parentRaw?.isEmpty == false) ? parentRaw : nil
            let dueMs = parseGoogleDueDateMillis(raw["due"] as? String, calendar: calendar)
            let pos = (raw["position"] as? String) ?? ""
            let upd = (raw["updated"] as? String) ?? ""

            activeNodes.append(RawNode(
                id: id,
                parentId: parentId,
                title: title,
                notes: notes,
                dueMillis: dueMs,
                links: links,
                position: pos,
                updated: upd
            ))
        }

        let topLevelIds = Set(activeNodes.filter { $0.parentId == nil }.map(\.id))
        var childrenByParent: [String: [RawNode]] = [:]
        var topNodes: [RawNode] = []

        for node in activeNodes {
            if let pid = node.parentId, topLevelIds.contains(pid) {
                childrenByParent[pid, default: []].append(node)
            } else {
                topNodes.append(node)
            }
        }

        topNodes.sort { $0.position < $1.position }

        return topNodes.compactMap { node in
            guard !excludedIds.contains(node.id) else { return nil }
            let children = (childrenByParent[node.id] ?? []).sorted { $0.position < $1.position }
            let subTitles = children.map { $0.title.isEmpty ? $0.notes : $0.title }.filter { !$0.isEmpty }
            let subIds = children.map(\.id)
            return GoogleTaskCandidate(
                id: node.id,
                taskListId: taskListId,
                title: node.title.isEmpty ? (node.links.first?.description ?? "Google Task") : node.title,
                notes: node.notes,
                dueEpochMillis: node.dueMillis,
                subtaskTitles: subTitles,
                subtaskIds: subIds,
                links: node.links,
                position: node.position,
                updatedAtRaw: node.updated
            )
        }
    }
}
