package com.pv.thingsbook.data.remote

import android.content.Context
import android.content.Intent
import android.net.Uri
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URI
import java.net.URL
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom
import java.time.LocalDate
import java.time.ZoneId
import java.util.Base64
import javax.inject.Inject
import javax.inject.Singleton

@Serializable
enum class GoogleTasksPostImportAction(val wireValue: String) {
    COMPLETE("COMPLETE"),
    DELETE("DELETE"),
    KEEP_OPEN("KEEP_OPEN");

    companion object {
        fun fromWire(raw: String?): GoogleTasksPostImportAction =
            entries.firstOrNull { it.wireValue.equals(raw?.trim(), ignoreCase = true) } ?: COMPLETE
    }
}

@Serializable
data class GoogleTaskListInfo(
    val id: String,
    val title: String
)

@Serializable
data class GoogleTaskLinkInfo(
    val type: String = "",
    val description: String = "",
    val link: String
)

@Serializable
data class GoogleTaskCandidate(
    val id: String,
    val taskListId: String,
    val title: String,
    val notes: String = "",
    val dueEpochMillis: Long? = null,
    val subtaskTitles: List<String> = emptyList(),
    val subtaskIds: List<String> = emptyList(),
    val links: List<GoogleTaskLinkInfo> = emptyList(),
    val position: String = "",
    val updatedAtRaw: String = ""
) {
    val hasEmailLink: Boolean
        get() = links.any {
            it.type.equals("email", ignoreCase = true) ||
                it.link.contains("mail.google.com", ignoreCase = true)
        }

    val composedMarkdownNotes: String
        get() {
            val sections = mutableListOf<String>()
            val trimmedNotes = notes.trim()
            if (trimmedNotes.isNotEmpty()) {
                sections += trimmedNotes
            }
            val formattedLinks = links.mapNotNull { item ->
                val url = item.link.trim()
                if (url.isEmpty()) return@mapNotNull null
                val desc = item.description.trim()
                val isMail = item.type.equals("email", ignoreCase = true) ||
                    url.contains("mail.google.com", ignoreCase = true)
                val label = desc.ifEmpty { if (isMail) "Gmail" else url }
                val prefix = if (isMail) "✉️ " else "🔗 "
                "[$prefix$label]($url)"
            }
            if (formattedLinks.isNotEmpty()) {
                sections += formattedLinks.joinToString("\n")
            }
            return sections.joinToString("\n\n")
        }
}

@Serializable
data class GoogleTasksConfigEnvelope(
    val clientId: String = GoogleTasksService.BUILT_IN_CLIENT_ID,
    val clientSecret: String = "",
    val refreshToken: String = "",
    val accountEmail: String = "",
    val selectedListId: String = "@default",
    val selectedListTitle: String = "",
    val autoImportToInbox: Boolean = false,
    val postImportAction: GoogleTasksPostImportAction = GoogleTasksPostImportAction.COMPLETE,
    val importedTaskIds: List<String> = emptyList(),
    val dismissedTaskIds: List<String> = emptyList(),
    val updatedAt: Long = 0L
) {
    fun normalized(): GoogleTasksConfigEnvelope = copy(
        clientId = clientId.trim().ifEmpty { GoogleTasksService.BUILT_IN_CLIENT_ID },
        clientSecret = clientSecret.trim(),
        refreshToken = refreshToken.trim(),
        accountEmail = accountEmail.trim(),
        selectedListId = selectedListId.trim().ifEmpty { "@default" },
        selectedListTitle = selectedListTitle.trim(),
        importedTaskIds = capDeduplicated(importedTaskIds, 2_000),
        dismissedTaskIds = capDeduplicated(dismissedTaskIds, 1_000)
    )

    val effectiveClientId: String
        get() = clientId.trim().ifEmpty { GoogleTasksService.BUILT_IN_CLIENT_ID }

    val isConnected: Boolean
        get() = refreshToken.trim().isNotEmpty()

    fun mergedWith(remote: GoogleTasksConfigEnvelope): GoogleTasksConfigEnvelope {
        val left = this.normalized()
        val right = remote.normalized()
        val unionImported = capDeduplicated(left.importedTaskIds + right.importedTaskIds, 2_000)
        val unionDismissed = capDeduplicated(left.dismissedTaskIds + right.dismissedTaskIds, 1_000)
        val winner = if (right.updatedAt > left.updatedAt) right else left
        return winner.copy(
            importedTaskIds = unionImported,
            dismissedTaskIds = unionDismissed
        )
    }

    companion object {
        fun capDeduplicated(ids: List<String>, limit: Int): List<String> {
            val seen = HashSet<String>()
            val reversedUnique = ArrayList<String>()
            for (i in ids.indices.reversed()) {
                val trimmed = ids[i].trim()
                if (trimmed.isNotEmpty() && seen.add(trimmed)) {
                    reversedUnique.add(trimmed)
                    if (reversedUnique.size >= limit) break
                }
            }
            reversedUnique.reverse()
            return reversedUnique
        }
    }
}

data class GoogleTasksAuthResult(
    val refreshToken: String,
    val accessToken: String,
    val email: String
)

class GoogleTasksException(message: String, cause: Throwable? = null) : Exception(message, cause)

@Singleton
class GoogleTasksService @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val tokenMutex = Mutex()
    private var cachedAccessToken: String? = null
    private var accessTokenExpiresAtMillis: Long = 0L

    private val prefs by lazy {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    fun loadLocalConfig(): GoogleTasksConfigEnvelope {
        val raw = prefs.getString(KEY_CONFIG_JSON, null) ?: return GoogleTasksConfigEnvelope()
        return runCatching {
            jsonCodec.decodeFromString<GoogleTasksConfigEnvelope>(raw).normalized()
        }.getOrElse { GoogleTasksConfigEnvelope() }
    }

    fun saveLocalConfig(config: GoogleTasksConfigEnvelope) {
        val normalized = config.normalized()
        val encoded = jsonCodec.encodeToString(normalized)
        prefs.edit().putString(KEY_CONFIG_JSON, encoded).apply()
    }

    suspend fun invalidateAccessToken() {
        tokenMutex.withLock {
            cachedAccessToken = null
            accessTokenExpiresAtMillis = 0L
        }
    }

    suspend fun authorizeInteractively(
        rawClientId: String = BUILT_IN_CLIENT_ID,
        rawClientSecret: String = ""
    ): GoogleTasksAuthResult = withContext(Dispatchers.IO) {
        val clientId = rawClientId.trim().ifEmpty { BUILT_IN_CLIENT_ID }
        val clientSecret = rawClientSecret.trim()

        val (verifier, challenge) = generatePKCEPair()
        val stateBytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val expectedState = base64UrlEncode(stateBytes)

        val authCode: String
        val redirectUri: String
        val customScheme = if (clientSecret.isEmpty()) reverseDnsClientScheme(clientId) else null

        if (customScheme != null) {
            redirectUri = "$customScheme:/oauth2redirect"
            val authUrl = buildAuthorizationUrl(
                clientId = clientId,
                redirectUri = redirectUri,
                state = expectedState,
                codeChallenge = challenge
            )
            val deferred = CompletableDeferred<Map<String, String>>()
            registerPendingCustomSchemeOAuth(expectedState, deferred)
            try {
                withContext(Dispatchers.Main) {
                    val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(authUrl)).apply {
                        addCategory(Intent.CATEGORY_BROWSABLE)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(browserIntent)
                }
                val params = withTimeout(180_000L) {
                    deferred.await()
                }
                val errParam = params["error"]
                if (!errParam.isNullOrBlank()) {
                    throw GoogleTasksException("Google OAuth error: $errParam")
                }
                val codeParam = params["code"].orEmpty()
                if (codeParam.isEmpty()) {
                    throw GoogleTasksException("Missing OAuth authorization code.")
                }
                authCode = codeParam
            } finally {
                clearPendingCustomSchemeOAuth(expectedState)
            }
        } else {
            val serverSocket = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
            serverSocket.soTimeout = 180_000
            try {
                val port = serverSocket.localPort
                redirectUri = "http://127.0.0.1:$port/callback"
                val authUrl = buildAuthorizationUrl(
                    clientId = clientId,
                    redirectUri = redirectUri,
                    state = expectedState,
                    codeChallenge = challenge
                )

                withContext(Dispatchers.Main) {
                    val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(authUrl)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(browserIntent)
                }

                val clientSocket = serverSocket.accept()
                clientSocket.use { sock ->
                    sock.soTimeout = 15_000
                    val reader = BufferedReader(InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8))
                    val requestLine = reader.readLine().orEmpty()
                    val rawPath = requestLine.split(' ').getOrNull(1) ?: "/"
                    val parsedUri = runCatching { URI("http://127.0.0.1$rawPath") }.getOrNull()
                    val params = parseQueryParams(parsedUri?.rawQuery.orEmpty())

                    val errParam = params["error"]
                    val stateParam = params["state"].orEmpty()
                    val codeParam = params["code"].orEmpty()
                    val isSuccess = errParam == null && stateParam == expectedState && codeParam.isNotEmpty()

                    val htmlBody = if (isSuccess) {
                        "<html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>" +
                            "<title>Thingsbook</title></head>" +
                            "<body style='font-family:sans-serif;text-align:center;padding:48px 24px;'>" +
                            "<h2>✅ Google Tasks connected</h2>" +
                            "<p>Returning to Thingsbook…</p>" +
                            "<script>setTimeout(function(){window.location.replace('thingsbook://oauth-callback?gtasks=1');},350);</script>" +
                            "</body></html>"
                    } else {
                        "<html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>" +
                            "<title>Thingsbook</title></head>" +
                            "<body style='font-family:sans-serif;text-align:center;padding:48px 24px;'>" +
                            "<h2>⚠️ Authorization failed</h2>" +
                            "<p>Please return to Thingsbook and try again.</p>" +
                            "</body></html>"
                    }

                    val bodyBytes = htmlBody.toByteArray(StandardCharsets.UTF_8)
                    val headers = "HTTP/1.1 200 OK\r\n" +
                        "Content-Type: text/html; charset=utf-8\r\n" +
                        "Content-Length: ${bodyBytes.size}\r\n" +
                        "Connection: close\r\n\r\n"
                    val out = sock.getOutputStream()
                    out.write(headers.toByteArray(StandardCharsets.UTF_8))
                    out.write(bodyBytes)
                    out.flush()

                    if (errParam != null) {
                        throw GoogleTasksException("Google OAuth error: $errParam")
                    }
                    if (stateParam != expectedState) {
                        throw GoogleTasksException("OAuth state mismatch.")
                    }
                    if (codeParam.isEmpty()) {
                        throw GoogleTasksException("Missing OAuth authorization code.")
                    }
                    authCode = codeParam
                }
            } finally {
                runCatching { serverSocket.close() }
            }
        }

        val (accessToken, refreshToken, expiresIn) = exchangeCodeForTokens(
            code = authCode,
            clientId = clientId,
            clientSecret = clientSecret,
            redirectUri = redirectUri,
            codeVerifier = verifier
        )

        tokenMutex.withLock {
            cachedAccessToken = accessToken
            accessTokenExpiresAtMillis = System.currentTimeMillis() + maxOf(60, expiresIn - 60) * 1000L
        }

        val email = runCatching { fetchUserEmail(accessToken) }.getOrDefault("")
        GoogleTasksAuthResult(
            refreshToken = refreshToken,
            accessToken = accessToken,
            email = email
        )
    }

    private fun exchangeCodeForTokens(
        code: String,
        clientId: String,
        clientSecret: String,
        redirectUri: String,
        codeVerifier: String
    ): Triple<String, String, Int> {
        val formPairs = mutableListOf(
            "code" to code,
            "client_id" to clientId,
            "redirect_uri" to redirectUri,
            "grant_type" to "authorization_code",
            "code_verifier" to codeVerifier
        )
        if (clientSecret.isNotEmpty()) {
            formPairs += "client_secret" to clientSecret
        }
        val (status, body) = executeFormPost("https://oauth2.googleapis.com/token", formPairs)
        val obj = runCatching { jsonCodec.parseToJsonElement(body).jsonObject }.getOrNull()
        val access = obj?.get("access_token")?.jsonPrimitive?.contentOrNull.orEmpty()
        if (status !in 200..299 || access.isEmpty()) {
            val desc = obj?.get("error_description")?.jsonPrimitive?.contentOrNull
                ?: obj?.get("error")?.jsonPrimitive?.contentOrNull
                ?: "HTTP $status"
            throw GoogleTasksException(desc)
        }
        val refresh = obj?.get("refresh_token")?.jsonPrimitive?.contentOrNull.orEmpty()
        if (refresh.isEmpty()) {
            throw GoogleTasksException("Google did not return a refresh_token. Please try connecting again.")
        }
        val expires = obj?.get("expires_in")?.jsonPrimitive?.intOrNull ?: 3600
        return Triple(access, refresh, expires)
    }

    private suspend fun validAccessToken(config: GoogleTasksConfigEnvelope): String = tokenMutex.withLock {
        val nowMs = System.currentTimeMillis()
        val existing = cachedAccessToken
        if (!existing.isNullOrEmpty() && nowMs < accessTokenExpiresAtMillis) {
            return@withLock existing
        }
        if (!config.isConnected) {
            throw GoogleTasksException("Google Tasks is not connected.")
        }

        val formPairs = mutableListOf(
            "client_id" to config.effectiveClientId,
            "refresh_token" to config.refreshToken,
            "grant_type" to "refresh_token"
        )
        if (config.clientSecret.isNotEmpty()) {
            formPairs += "client_secret" to config.clientSecret
        }

        val (status, body) = withContext(Dispatchers.IO) {
            executeFormPost("https://oauth2.googleapis.com/token", formPairs)
        }
        val obj = runCatching { jsonCodec.parseToJsonElement(body).jsonObject }.getOrNull()
        val access = obj?.get("access_token")?.jsonPrimitive?.contentOrNull.orEmpty()
        if (status !in 200..299 || access.isEmpty()) {
            val desc = obj?.get("error_description")?.jsonPrimitive?.contentOrNull
                ?: obj?.get("error")?.jsonPrimitive?.contentOrNull
                ?: "HTTP $status"
            throw GoogleTasksException(desc)
        }
        val expires = obj?.get("expires_in")?.jsonPrimitive?.intOrNull ?: 3600
        cachedAccessToken = access
        accessTokenExpiresAtMillis = nowMs + maxOf(60, expires - 60) * 1000L
        access
    }

    private fun fetchUserEmail(accessToken: String): String {
        val (status, body) = executeApiRequest(
            method = "GET",
            url = "https://www.googleapis.com/oauth2/v2/userinfo",
            accessToken = accessToken
        )
        if (status !in 200..299) return ""
        val obj = runCatching { jsonCodec.parseToJsonElement(body).jsonObject }.getOrNull()
        return obj?.get("email")?.jsonPrimitive?.contentOrNull.orEmpty()
    }

    suspend fun fetchTaskLists(config: GoogleTasksConfigEnvelope): List<GoogleTaskListInfo> {
        val token = validAccessToken(config)
        val (status, body) = withContext(Dispatchers.IO) {
            executeApiRequest(
                method = "GET",
                url = "https://tasks.googleapis.com/tasks/v1/users/@me/lists?maxResults=100",
                accessToken = token
            )
        }
        if (status !in 200..299) {
            throw GoogleTasksException("Google Tasks API ($status): $body")
        }
        return parseTaskListsJson(body)
    }

    suspend fun fetchPendingCandidates(config: GoogleTasksConfigEnvelope): List<GoogleTaskCandidate> {
        val token = validAccessToken(config)
        val listId = config.selectedListId.ifEmpty { "@default" }
        val encodedList = encodeUrlSegment(listId)

        val mergedItems = ArrayList<JsonObject>()
        var nextPageToken: String? = null
        var pagesFetched = 0

        while (pagesFetched < 3) {
            val queryBuilder = StringBuilder("showCompleted=false&showHidden=false&maxResults=100")
            if (!nextPageToken.isNullOrEmpty()) {
                queryBuilder.append("&pageToken=").append(URLEncoder.encode(nextPageToken, "UTF-8"))
            }
            val url = "https://tasks.googleapis.com/tasks/v1/lists/$encodedList/tasks?$queryBuilder"
            val (status, body) = withContext(Dispatchers.IO) {
                executeApiRequest(method = "GET", url = url, accessToken = token)
            }
            if (status !in 200..299) {
                throw GoogleTasksException("Google Tasks API ($status): $body")
            }
            val root = runCatching { jsonCodec.parseToJsonElement(body).jsonObject }.getOrNull()
            val items = root?.get("items") as? JsonArray
            if (items != null) {
                for (elem in items) {
                    (elem as? JsonObject)?.let { mergedItems.add(it) }
                }
            }
            nextPageToken = root?.get("nextPageToken")?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }
            pagesFetched += 1
            if (nextPageToken == null) break
        }

        val excluded = (config.importedTaskIds + config.dismissedTaskIds).toSet()
        return parseCandidatesFromJsonObjects(
            items = mergedItems,
            taskListId = listId,
            excludedIds = excluded
        )
    }

    suspend fun applyPostImportAction(
        candidate: GoogleTaskCandidate,
        config: GoogleTasksConfigEnvelope
    ) {
        when (config.postImportAction) {
            GoogleTasksPostImportAction.KEEP_OPEN -> return
            GoogleTasksPostImportAction.COMPLETE -> {
                val token = validAccessToken(config)
                val encodedList = encodeUrlSegment(candidate.taskListId.ifEmpty { "@default" })
                withContext(Dispatchers.IO) {
                    for (taskId in (listOf(candidate.id) + candidate.subtaskIds)) {
                        val encodedTask = encodeUrlSegment(taskId)
                        val url = "https://tasks.googleapis.com/tasks/v1/lists/$encodedList/tasks/$encodedTask"
                        runCatching {
                            executeApiRequest(
                                method = "PATCH",
                                url = url,
                                accessToken = token,
                                jsonBody = """{"status":"completed"}"""
                            )
                        }
                    }
                }
            }
            GoogleTasksPostImportAction.DELETE -> {
                val token = validAccessToken(config)
                val encodedList = encodeUrlSegment(candidate.taskListId.ifEmpty { "@default" })
                val encodedTask = encodeUrlSegment(candidate.id)
                val url = "https://tasks.googleapis.com/tasks/v1/lists/$encodedList/tasks/$encodedTask"
                withContext(Dispatchers.IO) {
                    runCatching {
                        executeApiRequest(
                            method = "DELETE",
                            url = url,
                            accessToken = token
                        )
                    }
                }
            }
        }
    }

    companion object {
        const val BUILT_IN_CLIENT_ID = "116792699915-lml3ku71k6trif91v2joccbct0see2s0.apps.googleusercontent.com"
        const val BUILT_IN_CALLBACK_SCHEME = "com.googleusercontent.apps.116792699915-lml3ku71k6trif91v2joccbct0see2s0"
        private const val PREFS_NAME = "thingsbook_google_tasks_prefs"
        private const val KEY_CONFIG_JSON = "google_tasks_config_v1"

        private val oauthCallbackLock = Any()
        @Volatile
        private var pendingOAuthState: String? = null
        @Volatile
        private var pendingOAuthDeferred: CompletableDeferred<Map<String, String>>? = null

        fun reverseDnsClientScheme(clientId: String): String? {
            val trimmed = clientId.trim()
            val suffix = ".apps.googleusercontent.com"
            if (!trimmed.lowercase().endsWith(suffix)) return null
            val prefix = trimmed.dropLast(suffix.length)
            if (prefix.isEmpty() || '/' in prefix) return null
            return "com.googleusercontent.apps.$prefix"
        }

        private fun registerPendingCustomSchemeOAuth(
            state: String,
            deferred: CompletableDeferred<Map<String, String>>
        ) {
            synchronized(oauthCallbackLock) {
                pendingOAuthDeferred?.cancel()
                pendingOAuthState = state
                pendingOAuthDeferred = deferred
            }
        }

        private fun clearPendingCustomSchemeOAuth(state: String) {
            synchronized(oauthCallbackLock) {
                if (pendingOAuthState == state) {
                    pendingOAuthState = null
                    pendingOAuthDeferred = null
                }
            }
        }

        fun handleIncomingOAuthRedirectUri(rawUri: String): Boolean {
            val parsed = runCatching { URI(rawUri.trim()) }.getOrNull() ?: return false
            val params = parseQueryParams(parsed.rawQuery.orEmpty())
            val state = params["state"].orEmpty()
            if (state.isEmpty()) return false
            synchronized(oauthCallbackLock) {
                val expected = pendingOAuthState
                val deferred = pendingOAuthDeferred
                if (expected != null && deferred != null && expected == state) {
                    pendingOAuthState = null
                    pendingOAuthDeferred = null
                    deferred.complete(params)
                    return true
                }
            }
            return false
        }

        private val jsonCodec = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
        }

        fun base64UrlEncode(bytes: ByteArray): String =
            Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

        fun generatePKCEPair(): Pair<String, String> {
            val randomBytes = ByteArray(32).also { SecureRandom().nextBytes(it) }
            val verifier = base64UrlEncode(randomBytes)
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(verifier.toByteArray(StandardCharsets.US_ASCII))
            val challenge = base64UrlEncode(digest)
            return verifier to challenge
        }

        private fun encodeUrlSegment(raw: String): String =
            URLEncoder.encode(raw, "UTF-8").replace("+", "%20").replace("%40", "@")

        private fun buildAuthorizationUrl(
            clientId: String,
            redirectUri: String,
            state: String,
            codeChallenge: String
        ): String {
            val params = listOf(
                "client_id" to clientId,
                "redirect_uri" to redirectUri,
                "response_type" to "code",
                "scope" to "https://www.googleapis.com/auth/tasks https://www.googleapis.com/auth/userinfo.email",
                "access_type" to "offline",
                "prompt" to "consent",
                "state" to state,
                "code_challenge" to codeChallenge,
                "code_challenge_method" to "S256"
            )
            val query = params.joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
            return "https://accounts.google.com/o/oauth2/v2/auth?$query"
        }

        private fun parseQueryParams(rawQuery: String): Map<String, String> {
            if (rawQuery.isBlank()) return emptyMap()
            val out = LinkedHashMap<String, String>()
            for (part in rawQuery.split('&')) {
                if (part.isBlank()) continue
                val eq = part.indexOf('=')
                val k = if (eq >= 0) part.substring(0, eq) else part
                val v = if (eq >= 0) part.substring(eq + 1) else ""
                out[URLDecoder.decode(k, "UTF-8")] = URLDecoder.decode(v, "UTF-8")
            }
            return out
        }

        private fun executeFormPost(url: String, pairs: List<Pair<String, String>>): Pair<Int, String> {
            val formBody = pairs.joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 12_000
                readTimeout = 15_000
                doOutput = true
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
            }
            return try {
                OutputStreamWriter(conn.outputStream, StandardCharsets.UTF_8).use { writer ->
                    writer.write(formBody)
                    writer.flush()
                }
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val text = stream?.bufferedReader(StandardCharsets.UTF_8)?.use { it.readText() }.orEmpty()
                code to text
            } finally {
                conn.disconnect()
            }
        }

        private fun executeApiRequest(
            method: String,
            url: String,
            accessToken: String,
            jsonBody: String? = null
        ): Pair<Int, String> {
            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 12_000
                readTimeout = 15_000
                useCaches = false
                setRequestProperty("Authorization", "Bearer $accessToken")
                if (method.equals("PATCH", ignoreCase = true)) {
                    requestMethod = "POST"
                    setRequestProperty("X-HTTP-Method-Override", "PATCH")
                } else {
                    requestMethod = method
                }
                if (jsonBody != null) {
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                }
            }
            return try {
                if (jsonBody != null) {
                    OutputStreamWriter(conn.outputStream, StandardCharsets.UTF_8).use { writer ->
                        writer.write(jsonBody)
                        writer.flush()
                    }
                }
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val text = stream?.bufferedReader(StandardCharsets.UTF_8)?.use { it.readText() }.orEmpty()
                code to text
            } finally {
                conn.disconnect()
            }
        }

        // MARK: - Deterministic Parsers (Shared Parity Contract)

        fun parseTaskListsJson(rawJson: String): List<GoogleTaskListInfo> {
            val root = runCatching { jsonCodec.parseToJsonElement(rawJson).jsonObject }.getOrNull()
                ?: return emptyList()
            val items = root["items"] as? JsonArray ?: return emptyList()
            return items.mapNotNull { elem ->
                val obj = elem as? JsonObject ?: return@mapNotNull null
                val id = (obj["id"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                if (id.isEmpty()) return@mapNotNull null
                val title = (obj["title"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                GoogleTaskListInfo(id = id, title = title.ifEmpty { "Tasks" })
            }
        }

        fun parseGoogleDueDateMillis(rawDue: String?, zoneId: ZoneId = ZoneId.systemDefault()): Long? {
            val trimmed = rawDue?.trim() ?: return null
            if (trimmed.length < 10) return null
            val datePrefix = trimmed.substring(0, 10)
            return runCatching {
                LocalDate.parse(datePrefix).atStartOfDay(zoneId).toInstant().toEpochMilli()
            }.getOrNull()
        }

        fun parseCandidatesFromTasksJson(
            rawJson: String,
            taskListId: String = "@default",
            excludedIds: Set<String> = emptySet(),
            zoneId: ZoneId = ZoneId.systemDefault()
        ): List<GoogleTaskCandidate> {
            val root = runCatching { jsonCodec.parseToJsonElement(rawJson).jsonObject }.getOrNull()
                ?: return emptyList()
            val items = (root["items"] as? JsonArray)?.mapNotNull { it as? JsonObject } ?: return emptyList()
            return parseCandidatesFromJsonObjects(
                items = items,
                taskListId = taskListId,
                excludedIds = excludedIds,
                zoneId = zoneId
            )
        }

        private data class RawTaskNode(
            val id: String,
            val parentId: String?,
            val title: String,
            val notes: String,
            val dueMillis: Long?,
            val links: List<GoogleTaskLinkInfo>,
            val position: String,
            val updated: String
        )

        private fun parseCandidatesFromJsonObjects(
            items: List<JsonObject>,
            taskListId: String,
            excludedIds: Set<String>,
            zoneId: ZoneId = ZoneId.systemDefault()
        ): List<GoogleTaskCandidate> {
            val activeNodes = ArrayList<RawTaskNode>()
            for (raw in items) {
                val deleted = (raw["deleted"] as? JsonPrimitive)?.booleanOrNull == true
                val hidden = (raw["hidden"] as? JsonPrimitive)?.booleanOrNull == true
                if (deleted || hidden) continue

                val status = (raw["status"] as? JsonPrimitive)?.contentOrNull ?: "needsAction"
                if (status.equals("completed", ignoreCase = true)) continue

                val id = (raw["id"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                if (id.isEmpty()) continue

                val title = (raw["title"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                val notes = (raw["notes"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()

                val rawLinks = (raw["links"] as? JsonArray) ?: JsonArray(emptyList())
                val links = rawLinks.mapNotNull { lElem ->
                    val lObj = lElem as? JsonObject ?: return@mapNotNull null
                    val href = (lObj["link"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
                    if (href.isEmpty()) return@mapNotNull null
                    GoogleTaskLinkInfo(
                        type = (lObj["type"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                        description = (lObj["description"] as? JsonPrimitive)?.contentOrNull.orEmpty(),
                        link = href
                    )
                }

                if (title.isEmpty() && notes.isEmpty() && links.isEmpty()) continue

                val parentId = (raw["parent"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                val dueMs = parseGoogleDueDateMillis((raw["due"] as? JsonPrimitive)?.contentOrNull, zoneId)
                val pos = (raw["position"] as? JsonPrimitive)?.contentOrNull.orEmpty()
                val upd = (raw["updated"] as? JsonPrimitive)?.contentOrNull.orEmpty()

                activeNodes.add(
                    RawTaskNode(
                        id = id,
                        parentId = parentId,
                        title = title,
                        notes = notes,
                        dueMillis = dueMs,
                        links = links,
                        position = pos,
                        updated = upd
                    )
                )
            }

            val topLevelIds = activeNodes.asSequence().filter { it.parentId == null }.map { it.id }.toSet()
            val childrenByParent = HashMap<String, MutableList<RawTaskNode>>()
            val topNodes = ArrayList<RawTaskNode>()

            for (node in activeNodes) {
                val pid = node.parentId
                if (pid != null && pid in topLevelIds) {
                    childrenByParent.getOrPut(pid) { ArrayList() }.add(node)
                } else {
                    topNodes.add(node)
                }
            }

            topNodes.sortBy { it.position }

            return topNodes.mapNotNull { node ->
                if (node.id in excludedIds) return@mapNotNull null
                val children = childrenByParent[node.id]?.sortedBy { it.position }.orEmpty()
                val subTitles = children.map { it.title.ifEmpty { it.notes } }.filter { it.isNotEmpty() }
                val subIds = children.map { it.id }
                GoogleTaskCandidate(
                    id = node.id,
                    taskListId = taskListId,
                    title = node.title.ifEmpty { node.links.firstOrNull()?.description?.ifEmpty { null } ?: "Google Task" },
                    notes = node.notes,
                    dueEpochMillis = node.dueMillis,
                    subtaskTitles = subTitles,
                    subtaskIds = subIds,
                    links = node.links,
                    position = node.position,
                    updatedAtRaw = node.updated
                )
            }
        }
    }
}
