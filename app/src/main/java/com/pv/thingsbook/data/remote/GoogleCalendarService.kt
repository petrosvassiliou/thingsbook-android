package com.pv.thingsbook.data.remote

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.pv.thingsbook.domain.model.ScheduleState
import com.pv.thingsbook.domain.model.TaskItem
import com.pv.thingsbook.domain.model.TaskStatus
import com.pv.thingsbook.domain.model.WhenEndDateMode
import com.pv.thingsbook.domain.model.WhenEndDateReconciler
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
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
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
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import javax.inject.Inject
import javax.inject.Singleton

@Serializable
enum class GoogleCalendarCompletedAction(val wireValue: String) {
    REMOVE("REMOVE"),
    MARK_DONE("MARK_DONE");

    companion object {
        fun fromWire(raw: String?): GoogleCalendarCompletedAction =
            entries.firstOrNull { it.wireValue.equals(raw?.trim(), ignoreCase = true) } ?: REMOVE
    }
}

@Serializable
data class GoogleCalendarConfigEnvelope(
    val clientId: String = GoogleTasksService.BUILT_IN_CLIENT_ID,
    val clientSecret: String = "",
    val refreshToken: String = "",
    val accountEmail: String = "",
    val calendarId: String = "",
    val calendarSummary: String = GoogleCalendarService.MANAGED_CALENDAR_NAME,
    val syncEnabled: Boolean = true,
    val syncTimeblockedTasks: Boolean = true,
    val syncAllDayScheduledTasks: Boolean = true,
    val syncUnscheduledDeadlines: Boolean = true,
    val twoWaySyncEnabled: Boolean = true,
    val completedTaskAction: GoogleCalendarCompletedAction = GoogleCalendarCompletedAction.REMOVE,
    val lastSyncedAt: Long = 0L,
    val updatedAt: Long = 0L
) {
    fun normalized(): GoogleCalendarConfigEnvelope = copy(
        clientId = clientId.trim().ifEmpty { GoogleTasksService.BUILT_IN_CLIENT_ID },
        clientSecret = clientSecret.trim(),
        refreshToken = refreshToken.trim(),
        accountEmail = accountEmail.trim(),
        calendarId = calendarId.trim(),
        calendarSummary = calendarSummary.trim().ifEmpty { GoogleCalendarService.MANAGED_CALENDAR_NAME }
    )

    val effectiveClientId: String
        get() = clientId.trim().ifEmpty { GoogleTasksService.BUILT_IN_CLIENT_ID }

    val isConnected: Boolean
        get() = refreshToken.trim().isNotEmpty()

    fun mergedWith(remote: GoogleCalendarConfigEnvelope): GoogleCalendarConfigEnvelope {
        val left = this.normalized()
        val right = remote.normalized()
        val winner = if (right.updatedAt > left.updatedAt) right else left
        val resolvedCalId = winner.calendarId.ifEmpty {
            left.calendarId.ifEmpty { right.calendarId }
        }
        return winner.copy(
            calendarId = resolvedCalId,
            lastSyncedAt = maxOf(left.lastSyncedAt, right.lastSyncedAt)
        )
    }
}

data class GoogleCalendarDesiredEvent(
    val eventId: String,
    val taskId: String,
    val kind: String,
    val summary: String,
    val descriptionText: String,
    val isAllDay: Boolean,
    val startDateYmd: String?,
    val endExclusiveDateYmd: String?,
    val startEpochMillis: Long?,
    val endEpochMillis: Long?,
    val timeZoneId: String,
    val scheduleFingerprint: String,
    val syncSignature: String,
    val taskUpdatedAt: Long
)

data class GoogleCalendarRemoteEvent(
    val eventId: String,
    val status: String,
    val taskId: String?,
    val kind: String,
    val summary: String,
    val isAllDay: Boolean,
    val startDateYmd: String?,
    val endExclusiveDateYmd: String?,
    val startEpochMillis: Long?,
    val endEpochMillis: Long?,
    val pushedFingerprint: String,
    val syncSignature: String,
    val pushedTaskUpdatedAt: Long,
    val remoteUpdatedMillis: Long
) {
    fun currentScheduleFingerprint(zone: ZoneId = ZoneId.systemDefault()): String {
        return if (isAllDay) {
            val prefix = if (kind == "DEADLINE") "DEADLINE" else "ALLDAY"
            "$prefix|${startDateYmd.orEmpty()}|${endExclusiveDateYmd.orEmpty()}"
        } else if (startEpochMillis != null && endEpochMillis != null) {
            val zdt = Instant.ofEpochMilli(startEpochMillis).atZone(zone)
            val ymd = zdt.toLocalDate().format(DateTimeFormatter.ISO_LOCAL_DATE)
            val startMins = (zdt.hour * 60 + zdt.minute).coerceIn(0, 1439)
            val durationMins = ((maxOf(startEpochMillis, endEpochMillis) - startEpochMillis) / 60_000L)
                .toInt()
                .coerceIn(5, 720)
            "TIMED|$ymd|$startMins|$durationMins"
        } else {
            ""
        }
    }
}

data class GoogleCalendarTaskPullUpdate(
    val taskId: String,
    val nextScheduleState: ScheduleState,
    val nextWhenMillis: Long?,
    val nextDeadlineMillis: Long?,
    val nextScheduledStartMinutes: Int?,
    val nextDurationMinutes: Int?,
    val appliedAtMillis: Long
)

data class GoogleCalendarSyncSummary(
    val calendarId: String,
    val pushedCount: Int,
    val deletedCount: Int,
    val pulledUpdates: List<GoogleCalendarTaskPullUpdate>
)

class GoogleCalendarException(message: String, cause: Throwable? = null) : Exception(message, cause)

@Singleton
class GoogleCalendarService @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val tokenMutex = Mutex()
    private var cachedAccessToken: String? = null
    private var accessTokenExpiresAtMillis: Long = 0L

    private val prefs by lazy {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    fun loadLocalConfig(): GoogleCalendarConfigEnvelope {
        val raw = prefs.getString(KEY_CONFIG_JSON, null) ?: return GoogleCalendarConfigEnvelope()
        return runCatching {
            jsonCodec.decodeFromString<GoogleCalendarConfigEnvelope>(raw).normalized()
        }.getOrElse { GoogleCalendarConfigEnvelope() }
    }

    fun saveLocalConfig(config: GoogleCalendarConfigEnvelope) {
        val normalized = config.normalized()
        prefs.edit().putString(KEY_CONFIG_JSON, jsonCodec.encodeToString(normalized)).apply()
    }

    suspend fun invalidateAccessToken() {
        tokenMutex.withLock {
            cachedAccessToken = null
            accessTokenExpiresAtMillis = 0L
        }
    }

    suspend fun authorizeInteractively(
        rawClientId: String = GoogleTasksService.BUILT_IN_CLIENT_ID,
        rawClientSecret: String = ""
    ): GoogleTasksAuthResult = withContext(Dispatchers.IO) {
        val clientId = rawClientId.trim().ifEmpty { GoogleTasksService.BUILT_IN_CLIENT_ID }
        val clientSecret = rawClientSecret.trim()

        val (verifier, challenge) = GoogleTasksService.generatePKCEPair()
        val stateBytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val expectedState = GoogleTasksService.base64UrlEncode(stateBytes)

        val authCode: String
        val redirectUri: String
        val customScheme = if (clientSecret.isEmpty()) GoogleTasksService.reverseDnsClientScheme(clientId) else null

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
                    throw GoogleCalendarException("Google OAuth error: $errParam")
                }
                val codeParam = params["code"].orEmpty()
                if (codeParam.isEmpty()) {
                    throw GoogleCalendarException("Missing OAuth authorization code.")
                }
                authCode = codeParam
            } finally {
                clearPendingCustomSchemeOAuth(expectedState)
            }
        } else {
            val serverSocket = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
            serverSocket.soTimeout = 180_000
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
                    addCategory(Intent.CATEGORY_BROWSABLE)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(browserIntent)
            }

            authCode = serverSocket.use { server ->
                server.accept().use { client ->
                    client.soTimeout = 15_000
                    val reader = BufferedReader(InputStreamReader(client.getInputStream(), StandardCharsets.UTF_8))
                    val requestLine = reader.readLine().orEmpty()
                    val rawPath = requestLine.split(" ").drop(1).firstOrNull().orEmpty().ifEmpty { "/" }
                    val parsedUri = URI("http://127.0.0.1$rawPath")
                    val params = parseQueryParams(parsedUri.rawQuery.orEmpty())
                    val errParam = params["error"]
                    val stateParam = params["state"].orEmpty()
                    val codeParam = params["code"].orEmpty()
                    val ok = errParam == null && stateParam == expectedState && codeParam.isNotEmpty()
                    val html = if (ok) {
                        "<html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'></head><body style='font-family:sans-serif;text-align:center;padding:48px 20px;'><h2>✅ Google Calendar connected to Thingsbook</h2><p>You can return to the Thingsbook app now.</p></body></html>"
                    } else {
                        "<html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'></head><body style='font-family:sans-serif;text-align:center;padding:48px 20px;'><h2>⚠️ Google Calendar authorization failed</h2><p>Please return to Thingsbook and try again.</p></body></html>"
                    }
                    val htmlBytes = html.toByteArray(StandardCharsets.UTF_8)
                    val writer = OutputStreamWriter(client.getOutputStream(), StandardCharsets.UTF_8)
                    writer.write("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ${htmlBytes.size}\r\nConnection: close\r\n\r\n$html")
                    writer.flush()

                    if (errParam != null) throw GoogleCalendarException("Google OAuth error: $errParam")
                    if (stateParam != expectedState) throw GoogleCalendarException("OAuth state mismatch.")
                    if (codeParam.isEmpty()) throw GoogleCalendarException("Missing OAuth authorization code.")
                    codeParam
                }
            }
        }

        val tokenJson = postFormUrlEncoded(
            url = "https://oauth2.googleapis.com/token",
            params = buildMap {
                put("code", authCode)
                put("client_id", clientId)
                if (clientSecret.isNotEmpty()) put("client_secret", clientSecret)
                put("redirect_uri", redirectUri)
                put("grant_type", "authorization_code")
                put("code_verifier", verifier)
            }
        )

        val accessToken = tokenJson["access_token"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val refreshToken = tokenJson["refresh_token"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val expiresIn = tokenJson["expires_in"]?.jsonPrimitive?.intOrNull ?: 3600
        if (accessToken.isEmpty() || refreshToken.isEmpty()) {
            throw GoogleCalendarException("Google did not return an OAuth refresh_token. Please try connecting again.")
        }

        tokenMutex.withLock {
            cachedAccessToken = accessToken
            accessTokenExpiresAtMillis = System.currentTimeMillis() + maxOf(60, expiresIn - 60) * 1000L
        }

        val email = runCatching { fetchUserEmail(accessToken) }.getOrDefault("")
        GoogleTasksAuthResult(refreshToken = refreshToken, accessToken = accessToken, email = email)
    }

    private suspend fun validAccessToken(config: GoogleCalendarConfigEnvelope): String = tokenMutex.withLock {
        val now = System.currentTimeMillis()
        val current = cachedAccessToken
        if (!current.isNullOrEmpty() && now < accessTokenExpiresAtMillis) {
            return@withLock current
        }
        val cleanRefresh = config.refreshToken.trim()
        val cleanClientId = config.effectiveClientId
        if (cleanRefresh.isEmpty() || cleanClientId.isEmpty()) {
            throw GoogleCalendarException("Google Calendar is not connected.")
        }

        val tokenJson = withContext(Dispatchers.IO) {
            postFormUrlEncoded(
                url = "https://oauth2.googleapis.com/token",
                params = buildMap {
                    put("client_id", cleanClientId)
                    if (config.clientSecret.isNotBlank()) put("client_secret", config.clientSecret.trim())
                    put("refresh_token", cleanRefresh)
                    put("grant_type", "refresh_token")
                }
            )
        }
        val access = tokenJson["access_token"]?.jsonPrimitive?.contentOrNull.orEmpty()
        if (access.isEmpty()) {
            throw GoogleCalendarException("Failed to refresh Google Calendar access token.")
        }
        val expires = tokenJson["expires_in"]?.jsonPrimitive?.intOrNull ?: 3600
        cachedAccessToken = access
        accessTokenExpiresAtMillis = now + maxOf(60, expires - 60) * 1000L
        access
    }

    suspend fun ensureThingsbookCalendar(config: GoogleCalendarConfigEnvelope): String = withContext(Dispatchers.IO) {
        val token = validAccessToken(config)
        val existingId = config.calendarId.trim()
        if (existingId.isNotEmpty()) {
            val encodedId = encodeUrlSegment(existingId)
            val (code, body) = executeJsonRequest(
                method = "GET",
                url = "https://www.googleapis.com/calendar/v3/calendars/$encodedId",
                bearerToken = token,
                jsonBody = null
            )
            if (code in 200..299) {
                val id = runCatching {
                    jsonCodec.parseToJsonElement(body).jsonObject["id"]?.jsonPrimitive?.contentOrNull
                }.getOrNull().orEmpty()
                if (id.isNotEmpty()) return@withContext id
            } else if (code != 404 && code != 410) {
                throw GoogleCalendarException("Google Calendar API error ($code): ${extractErrorDetail(body)}")
            }
        }

        val createPayload = buildJsonObject {
            put("summary", MANAGED_CALENDAR_NAME)
            put("description", "Tasks, multi-day spans, deadlines, and timeblocks synced with Thingsbook.")
            put("timeZone", ZoneId.systemDefault().id)
        }
        val (status, respBody) = executeJsonRequest(
            method = "POST",
            url = "https://www.googleapis.com/calendar/v3/calendars",
            bearerToken = token,
            jsonBody = jsonCodec.encodeToString(JsonObject.serializer(), createPayload)
        )
        if (status !in 200..299) {
            throw GoogleCalendarException("Google Calendar creation error ($status): ${extractErrorDetail(respBody)}")
        }
        val newCalId = jsonCodec.parseToJsonElement(respBody).jsonObject["id"]?.jsonPrimitive?.contentOrNull.orEmpty()
        if (newCalId.isEmpty()) {
            throw GoogleCalendarException("Google Calendar creation returned empty ID.")
        }
        newCalId
    }

    suspend fun syncTwoWay(
        tasks: List<TaskItem>,
        config: GoogleCalendarConfigEnvelope,
        whenEndDateMode: WhenEndDateMode,
        zone: ZoneId = ZoneId.systemDefault()
    ): GoogleCalendarSyncSummary = withContext(Dispatchers.IO) {
        val resolvedCalId = ensureThingsbookCalendar(config)
        val workingConfig = config.copy(calendarId = resolvedCalId)
        val token = validAccessToken(workingConfig)

        val remoteEvents = listManagedEvents(resolvedCalId, token)
        val remoteByEventId = remoteEvents.associateBy { it.eventId }
        val remoteByTaskId = HashMap<String, GoogleCalendarRemoteEvent>()
        for (rev in remoteEvents) {
            val tid = rev.taskId
            if (!tid.isNullOrBlank()) {
                remoteByTaskId[tid] = rev
            }
        }

        val nowMs = System.currentTimeMillis()
        val todayMs = LocalDate.now(zone).atStartOfDay(zone).toInstant().toEpochMilli()

        val pulledUpdates = ArrayList<GoogleCalendarTaskPullUpdate>()
        val effectiveTasks = ArrayList<TaskItem>(tasks.size)

        for (task in tasks) {
            val rev = remoteByTaskId[task.id] ?: remoteByEventId[deterministicEventId(task.id)]
            val pull = if (rev != null) {
                computePullUpdateIfChangedInCalendar(
                    remoteEvent = rev,
                    localTask = task,
                    config = workingConfig,
                    whenEndDateMode = whenEndDateMode,
                    todayMillis = todayMs,
                    nowMillis = nowMs,
                    zone = zone
                )
            } else {
                null
            }

            if (pull != null) {
                pulledUpdates += pull
                effectiveTasks += task.copy(
                    scheduleState = pull.nextScheduleState,
                    whenDate = pull.nextWhenMillis,
                    deadline = pull.nextDeadlineMillis,
                    scheduledStartMinutes = pull.nextScheduledStartMinutes,
                    durationMinutes = pull.nextDurationMinutes,
                    updatedAt = pull.appliedAtMillis
                )
            } else {
                effectiveTasks += task
            }
        }

        val desiredByEventId = LinkedHashMap<String, GoogleCalendarDesiredEvent>()
        for (task in effectiveTasks) {
            val desired = buildDesiredEventPayload(
                task = task,
                config = workingConfig,
                todayMillis = todayMs,
                zone = zone
            )
            if (desired != null) {
                desiredByEventId[desired.eventId] = desired
            }
        }

        var pushedCount = 0
        for (desired in desiredByEventId.values) {
            val existingRemote = remoteByEventId[desired.eventId]
            val needsUpsert = if (existingRemote != null) {
                existingRemote.status.equals("cancelled", ignoreCase = true) ||
                    existingRemote.syncSignature != desired.syncSignature ||
                    existingRemote.pushedFingerprint != desired.scheduleFingerprint
            } else {
                true
            }
            if (needsUpsert) {
                upsertEvent(
                    desired = desired,
                    calendarId = resolvedCalId,
                    accessToken = token,
                    existsRemotely = existingRemote != null
                )
                pushedCount += 1
            }
        }

        var deletedCount = 0
        for (rev in remoteEvents) {
            if (rev.status.equals("cancelled", ignoreCase = true)) continue
            val isManaged = !rev.taskId.isNullOrBlank() || rev.eventId.startsWith("tb")
            if (isManaged && !desiredByEventId.containsKey(rev.eventId)) {
                runCatching {
                    deleteEvent(rev.eventId, resolvedCalId, token)
                    deletedCount += 1
                }
            }
        }

        GoogleCalendarSyncSummary(
            calendarId = resolvedCalId,
            pushedCount = pushedCount,
            deletedCount = deletedCount,
            pulledUpdates = pulledUpdates
        )
    }

    private fun listManagedEvents(calendarId: String, accessToken: String): List<GoogleCalendarRemoteEvent> {
        val encodedCalId = encodeUrlSegment(calendarId)
        val allEvents = ArrayList<GoogleCalendarRemoteEvent>()
        var pageToken: String? = null
        var pageGuard = 0

        do {
            val urlBuilder = StringBuilder(
                "https://www.googleapis.com/calendar/v3/calendars/$encodedCalId/events?maxResults=2500&singleEvents=false&showDeleted=false"
            )
            if (!pageToken.isNullOrBlank()) {
                urlBuilder.append("&pageToken=").append(URLEncoder.encode(pageToken, "UTF-8"))
            }
            val (code, body) = executeJsonRequest("GET", urlBuilder.toString(), accessToken, null)
            if (code !in 200..299) {
                throw GoogleCalendarException("Google Calendar events list error ($code): ${extractErrorDetail(body)}")
            }
            val obj = jsonCodec.parseToJsonElement(body).jsonObject
            val items = obj["items"]?.jsonArray.orEmpty()
            for (el in items) {
                parseRemoteEvent(el.jsonObject)?.let { allEvents += it }
            }
            pageToken = obj["nextPageToken"]?.jsonPrimitive?.contentOrNull
            pageGuard += 1
        } while (!pageToken.isNullOrBlank() && pageGuard < 5)

        return allEvents
    }

    private fun upsertEvent(
        desired: GoogleCalendarDesiredEvent,
        calendarId: String,
        accessToken: String,
        existsRemotely: Boolean
    ) {
        val encodedCalId = encodeUrlSegment(calendarId)
        if (!existsRemotely) {
            val postJson = serializeEventBody(desired, includeId = true)
            val (code, body) = executeJsonRequest(
                method = "POST",
                url = "https://www.googleapis.com/calendar/v3/calendars/$encodedCalId/events",
                bearerToken = accessToken,
                jsonBody = postJson
            )
            if (code in 200..299) return
            if (code != 409) {
                throw GoogleCalendarException("Google Calendar event insert error ($code): ${extractErrorDetail(body)}")
            }
        }

        val encodedEvId = encodeUrlSegment(desired.eventId)
        val putJson = serializeEventBody(desired, includeId = false)
        val (putCode, putBody) = executeJsonRequest(
            method = "PUT",
            url = "https://www.googleapis.com/calendar/v3/calendars/$encodedCalId/events/$encodedEvId",
            bearerToken = accessToken,
            jsonBody = putJson
        )
        if (putCode !in 200..299) {
            throw GoogleCalendarException("Google Calendar event update error ($putCode): ${extractErrorDetail(putBody)}")
        }
    }

    private fun deleteEvent(eventId: String, calendarId: String, accessToken: String) {
        val encodedCalId = encodeUrlSegment(calendarId)
        val encodedEvId = encodeUrlSegment(eventId)
        val (code, _) = executeJsonRequest(
            method = "DELETE",
            url = "https://www.googleapis.com/calendar/v3/calendars/$encodedCalId/events/$encodedEvId",
            bearerToken = accessToken,
            jsonBody = null
        )
        if (code !in 200..299 && code != 404 && code != 410) {
            throw GoogleCalendarException("Google Calendar event delete error ($code)")
        }
    }

    private fun fetchUserEmail(accessToken: String): String {
        val (code, body) = executeJsonRequest(
            method = "GET",
            url = "https://www.googleapis.com/oauth2/v2/userinfo",
            bearerToken = accessToken,
            jsonBody = null
        )
        if (code !in 200..299) return ""
        return runCatching {
            jsonCodec.parseToJsonElement(body).jsonObject["email"]?.jsonPrimitive?.contentOrNull.orEmpty()
        }.getOrDefault("")
    }

    private fun postFormUrlEncoded(url: String, params: Map<String, String>): JsonObject {
        val formBody = params.entries.joinToString("&") { (k, v) ->
            "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
        }
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 12_000
            readTimeout = 15_000
            doOutput = true
            setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
        }
        try {
            conn.outputStream.use { out ->
                out.write(formBody.toByteArray(StandardCharsets.UTF_8))
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader(StandardCharsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (code !in 200..299) {
                throw GoogleCalendarException("OAuth token request failed ($code): ${extractErrorDetail(text)}")
            }
            return jsonCodec.parseToJsonElement(text).jsonObject
        } finally {
            conn.disconnect()
        }
    }

    private fun executeJsonRequest(
        method: String,
        url: String,
        bearerToken: String,
        jsonBody: String?
    ): Pair<Int, String> {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 12_000
            readTimeout = 20_000
            setRequestProperty("Authorization", "Bearer $bearerToken")
            if (jsonBody != null) {
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=UTF-8")
            }
        }
        return try {
            if (jsonBody != null) {
                conn.outputStream.use { out ->
                    out.write(jsonBody.toByteArray(StandardCharsets.UTF_8))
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

    companion object {
        const val MANAGED_CALENDAR_NAME = "Thingsbook"
        const val OAUTH_SCOPE =
            "https://www.googleapis.com/auth/calendar.app.created https://www.googleapis.com/auth/userinfo.email"
        private const val PREFS_NAME = "thingsbook_google_calendar_prefs"
        private const val KEY_CONFIG_JSON = "google_calendar_config_v1"

        private val oauthCallbackLock = Any()
        @Volatile
        private var pendingOAuthState: String? = null
        @Volatile
        private var pendingOAuthDeferred: CompletableDeferred<Map<String, String>>? = null

        private val jsonCodec = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
        }

        fun isManagedThingsbookCalendarTitle(rawTitle: String): Boolean =
            rawTitle.trim().equals(MANAGED_CALENDAR_NAME, ignoreCase = true)

        /** Deterministic 42-char base32hex-valid Google Calendar event ID (`[0-9a-v]`). */
        fun deterministicEventId(taskId: String): String {
            val normalized = "tbcal:" + taskId.trim()
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(normalized.toByteArray(StandardCharsets.UTF_8))
            val hex = digest.joinToString("") { "%02x".format(it) }
            return "tb" + hex.take(40)
        }

        fun shortSha256Hex(input: String, length: Int = 24): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(input.toByteArray(StandardCharsets.UTF_8))
            return digest.joinToString("") { "%02x".format(it) }.take(length.coerceAtLeast(8))
        }

        fun buildDesiredEventPayload(
            task: TaskItem,
            config: GoogleCalendarConfigEnvelope,
            todayMillis: Long,
            zone: ZoneId = ZoneId.systemDefault()
        ): GoogleCalendarDesiredEvent? {
            if (task.isDeleted) return null
            if (task.status != TaskStatus.OPEN) {
                if (task.status != TaskStatus.COMPLETED ||
                    config.completedTaskAction != GoogleCalendarCompletedAction.MARK_DONE
                ) {
                    return null
                }
            }

            val todayDate = Instant.ofEpochMilli(todayMillis).atZone(zone).toLocalDate()
            val minHorizon = todayDate.minusDays(14)
            val maxHorizon = todayDate.plusDays(365)
            val tzId = zone.id

            val baseTitle = task.title.trim().ifEmpty { "To-Do" }
            val descSections = ArrayList<String>()
            val cleanNotes = task.notes.trim()
            if (cleanNotes.isNotEmpty()) {
                descSections += cleanNotes
            }
            val activeChecklist = task.checklistItems.filter { !it.isDeleted }.sortedBy { it.sortOrder }
            if (activeChecklist.isNotEmpty()) {
                descSections += activeChecklist.joinToString("\n") { item ->
                    "${if (item.isCompleted) "☑" else "☐"} ${item.title}"
                }
            }
            descSections += "🔗 thingsbook://task/${task.id}"
            val descriptionText = descSections.joinToString("\n\n")
            val evId = deterministicEventId(task.id)

            // 1. Timed Timeblock
            val whenMs = task.whenDate
            val startMins = task.scheduledStartMinutes
            if (whenMs != null && startMins != null && config.syncTimeblockedTasks) {
                val whenDate = Instant.ofEpochMilli(whenMs).atZone(zone).toLocalDate()
                if (whenDate.isBefore(minHorizon) || whenDate.isAfter(maxHorizon)) return null
                val safeMins = startMins.coerceIn(0, 1439)
                val startZdt = whenDate.atTime(safeMins / 60, safeMins % 60).atZone(zone)
                val durationMins = (task.durationMinutes ?: 30).coerceIn(5, 720)
                val endZdt = startZdt.plusMinutes(durationMins.toLong())
                val ymd = whenDate.format(DateTimeFormatter.ISO_LOCAL_DATE)
                val summary = if (task.status == TaskStatus.COMPLETED) "✓ $baseTitle" else baseTitle
                val fp = "TIMED|$ymd|$safeMins|$durationMins"
                val sig = shortSha256Hex("$fp|$summary|$descriptionText|${task.status.name}")
                return GoogleCalendarDesiredEvent(
                    eventId = evId,
                    taskId = task.id,
                    kind = "TIMED",
                    summary = summary,
                    descriptionText = descriptionText,
                    isAllDay = false,
                    startDateYmd = null,
                    endExclusiveDateYmd = null,
                    startEpochMillis = startZdt.toInstant().toEpochMilli(),
                    endEpochMillis = endZdt.toInstant().toEpochMilli(),
                    timeZoneId = tzId,
                    scheduleFingerprint = fp,
                    syncSignature = sig,
                    taskUpdatedAt = task.updatedAt
                )
            }

            // 2. All-Day / Multi-Day Scheduled Task
            if (whenMs != null &&
                startMins == null &&
                config.syncAllDayScheduledTasks &&
                (task.scheduleState == ScheduleState.TODAY ||
                    task.scheduleState == ScheduleState.THIS_EVENING ||
                    task.scheduleState == ScheduleState.UPCOMING)
            ) {
                val startDate = Instant.ofEpochMilli(whenMs).atZone(zone).toLocalDate()
                val endInclusiveDate = task.deadline?.let { dl ->
                    val dlDate = Instant.ofEpochMilli(dl).atZone(zone).toLocalDate()
                    if (dlDate.isAfter(startDate)) dlDate else startDate
                } ?: startDate
                if (endInclusiveDate.isBefore(minHorizon) || startDate.isAfter(maxHorizon)) return null

                val startYmd = startDate.format(DateTimeFormatter.ISO_LOCAL_DATE)
                val endExclusiveYmd = endInclusiveDate.plusDays(1).format(DateTimeFormatter.ISO_LOCAL_DATE)
                val summary = if (task.status == TaskStatus.COMPLETED) "✓ $baseTitle" else baseTitle
                val fp = "ALLDAY|$startYmd|$endExclusiveYmd"
                val sig = shortSha256Hex("$fp|$summary|$descriptionText|${task.status.name}")
                return GoogleCalendarDesiredEvent(
                    eventId = evId,
                    taskId = task.id,
                    kind = "ALLDAY",
                    summary = summary,
                    descriptionText = descriptionText,
                    isAllDay = true,
                    startDateYmd = startYmd,
                    endExclusiveDateYmd = endExclusiveYmd,
                    startEpochMillis = null,
                    endEpochMillis = null,
                    timeZoneId = tzId,
                    scheduleFingerprint = fp,
                    syncSignature = sig,
                    taskUpdatedAt = task.updatedAt
                )
            }

            // 3. Unscheduled Deadline / Milestone
            val dlMs = task.deadline
            if (whenMs == null && dlMs != null && config.syncUnscheduledDeadlines) {
                val dlDate = Instant.ofEpochMilli(dlMs).atZone(zone).toLocalDate()
                if (dlDate.isBefore(minHorizon) || dlDate.isAfter(maxHorizon)) return null
                val startYmd = dlDate.format(DateTimeFormatter.ISO_LOCAL_DATE)
                val endExclusiveYmd = dlDate.plusDays(1).format(DateTimeFormatter.ISO_LOCAL_DATE)
                val marker = if (task.isMilestone) "◆ " else "🚩 "
                val markedTitle = if (baseTitle.startsWith("◆") || baseTitle.startsWith("🚩")) {
                    baseTitle
                } else {
                    "$marker$baseTitle"
                }
                val summary = if (task.status == TaskStatus.COMPLETED) "✓ $markedTitle" else markedTitle
                val fp = "DEADLINE|$startYmd|$endExclusiveYmd"
                val sig = shortSha256Hex("$fp|$summary|$descriptionText|${task.status.name}")
                return GoogleCalendarDesiredEvent(
                    eventId = evId,
                    taskId = task.id,
                    kind = "DEADLINE",
                    summary = summary,
                    descriptionText = descriptionText,
                    isAllDay = true,
                    startDateYmd = startYmd,
                    endExclusiveDateYmd = endExclusiveYmd,
                    startEpochMillis = null,
                    endEpochMillis = null,
                    timeZoneId = tzId,
                    scheduleFingerprint = fp,
                    syncSignature = sig,
                    taskUpdatedAt = task.updatedAt
                )
            }

            return null
        }

        fun computePullUpdateIfChangedInCalendar(
            remoteEvent: GoogleCalendarRemoteEvent,
            localTask: TaskItem,
            config: GoogleCalendarConfigEnvelope,
            whenEndDateMode: WhenEndDateMode,
            todayMillis: Long,
            nowMillis: Long = System.currentTimeMillis(),
            zone: ZoneId = ZoneId.systemDefault()
        ): GoogleCalendarTaskPullUpdate? {
            if (!config.twoWaySyncEnabled ||
                localTask.status != TaskStatus.OPEN ||
                localTask.isDeleted ||
                remoteEvent.status.equals("cancelled", ignoreCase = true) ||
                remoteEvent.pushedFingerprint.isBlank()
            ) {
                return null
            }

            val currentRemoteFp = remoteEvent.currentScheduleFingerprint(zone)
            if (currentRemoteFp.isBlank() || currentRemoteFp == remoteEvent.pushedFingerprint) {
                return null
            }

            val remoteHorizon = maxOf(remoteEvent.pushedTaskUpdatedAt, remoteEvent.remoteUpdatedMillis)
            if (remoteHorizon > 0L && localTask.updatedAt > remoteHorizon) {
                return null
            }

            val todayDate = Instant.ofEpochMilli(todayMillis).atZone(zone).toLocalDate()
            val appliedStamp = maxOf(nowMillis, maxOf(localTask.updatedAt + 1L, remoteEvent.remoteUpdatedMillis))

            if (remoteEvent.isAllDay) {
                val startDate = runCatching { LocalDate.parse(remoteEvent.startDateYmd.orEmpty()) }.getOrNull()
                    ?: return null
                val endExclusiveDate = runCatching { LocalDate.parse(remoteEvent.endExclusiveDateYmd.orEmpty()) }.getOrNull()
                    ?: return null
                val inclusiveEndDate = if (endExclusiveDate.minusDays(1).isAfter(startDate)) {
                    endExclusiveDate.minusDays(1)
                } else {
                    startDate
                }
                val startDayMillis = startDate.atStartOfDay(zone).toInstant().toEpochMilli()

                if (remoteEvent.kind == "DEADLINE" && localTask.whenDate == null) {
                    if (localTask.deadline == startDayMillis) return null
                    return GoogleCalendarTaskPullUpdate(
                        taskId = localTask.id,
                        nextScheduleState = localTask.scheduleState,
                        nextWhenMillis = null,
                        nextDeadlineMillis = startDayMillis,
                        nextScheduledStartMinutes = null,
                        nextDurationMinutes = localTask.durationMinutes,
                        appliedAtMillis = appliedStamp
                    )
                }

                val nextSchedule = if (!startDate.isAfter(todayDate)) {
                    if (localTask.scheduleState == ScheduleState.THIS_EVENING && startDate == todayDate) {
                        ScheduleState.THIS_EVENING
                    } else {
                        ScheduleState.TODAY
                    }
                } else {
                    ScheduleState.UPCOMING
                }

                val nextDeadline = if (ChronoUnit.DAYS.between(startDate, inclusiveEndDate) > 0L) {
                    inclusiveEndDate.atStartOfDay(zone).toInstant().toEpochMilli()
                } else {
                    WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                        oldWhenMillis = localTask.whenDate,
                        oldDeadlineMillis = localTask.deadline,
                        newWhenMillis = startDayMillis,
                        mode = whenEndDateMode,
                        zone = zone
                    )
                }

                return GoogleCalendarTaskPullUpdate(
                    taskId = localTask.id,
                    nextScheduleState = nextSchedule,
                    nextWhenMillis = startDayMillis,
                    nextDeadlineMillis = nextDeadline,
                    nextScheduledStartMinutes = null,
                    nextDurationMinutes = localTask.durationMinutes,
                    appliedAtMillis = appliedStamp
                )
            } else {
                val startMs = remoteEvent.startEpochMillis ?: return null
                val endMs = remoteEvent.endEpochMillis ?: return null
                val startZdt = Instant.ofEpochMilli(startMs).atZone(zone)
                val startDate = startZdt.toLocalDate()
                val startDayMillis = startDate.atStartOfDay(zone).toInstant().toEpochMilli()
                val nextStartMins = (startZdt.hour * 60 + startZdt.minute).coerceIn(0, 1439)
                val nextDurationMins = ((maxOf(startMs, endMs) - startMs) / 60_000L).toInt().coerceIn(5, 720)

                val nextSchedule = if (!startDate.isAfter(todayDate)) {
                    if (localTask.scheduleState == ScheduleState.THIS_EVENING && startDate == todayDate) {
                        ScheduleState.THIS_EVENING
                    } else {
                        ScheduleState.TODAY
                    }
                } else {
                    ScheduleState.UPCOMING
                }

                val nextDeadline = WhenEndDateReconciler.reconcileDeadlineOnWhenChange(
                    oldWhenMillis = localTask.whenDate,
                    oldDeadlineMillis = localTask.deadline,
                    newWhenMillis = startDayMillis,
                    mode = whenEndDateMode,
                    zone = zone
                )

                return GoogleCalendarTaskPullUpdate(
                    taskId = localTask.id,
                    nextScheduleState = nextSchedule,
                    nextWhenMillis = startDayMillis,
                    nextDeadlineMillis = nextDeadline,
                    nextScheduledStartMinutes = nextStartMins,
                    nextDurationMinutes = nextDurationMins,
                    appliedAtMillis = appliedStamp
                )
            }
        }

        fun parseRemoteEvent(raw: JsonObject): GoogleCalendarRemoteEvent? {
            val eventId = raw["id"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: return null
            val status = raw["status"]?.jsonPrimitive?.contentOrNull ?: "confirmed"
            val summary = raw["summary"]?.jsonPrimitive?.contentOrNull.orEmpty()
            val startObj = raw["start"]?.jsonObject
            val endObj = raw["end"]?.jsonObject

            val startDateYmd = startObj?.get("date")?.jsonPrimitive?.contentOrNull
            val endDateYmd = endObj?.get("date")?.jsonPrimitive?.contentOrNull
            val isAllDay = startDateYmd != null

            val startDtStr = startObj?.get("dateTime")?.jsonPrimitive?.contentOrNull
            val endDtStr = endObj?.get("dateTime")?.jsonPrimitive?.contentOrNull
            val startMs = startDtStr?.let { parseRfc3339Millis(it) }
            val endMs = endDtStr?.let { parseRfc3339Millis(it) }

            val priv = raw["extendedProperties"]?.jsonObject?.get("private")?.jsonObject
            val taskId = priv?.get("thingsbookTaskId")?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
            val kind = priv?.get("thingsbookKind")?.jsonPrimitive?.contentOrNull
                ?: if (isAllDay) "ALLDAY" else "TIMED"
            val pushedFp = priv?.get("thingsbookFp")?.jsonPrimitive?.contentOrNull.orEmpty()
            val syncSig = priv?.get("thingsbookSyncSig")?.jsonPrimitive?.contentOrNull.orEmpty()
            val pushedUpdated = priv?.get("thingsbookUpdatedAt")?.jsonPrimitive?.contentOrNull?.toLongOrNull() ?: 0L
            val remoteUpdated = raw["updated"]?.jsonPrimitive?.contentOrNull?.let { parseRfc3339Millis(it) } ?: 0L

            return GoogleCalendarRemoteEvent(
                eventId = eventId,
                status = status,
                taskId = taskId,
                kind = kind,
                summary = summary,
                isAllDay = isAllDay,
                startDateYmd = startDateYmd,
                endExclusiveDateYmd = endDateYmd,
                startEpochMillis = startMs,
                endEpochMillis = endMs,
                pushedFingerprint = pushedFp,
                syncSignature = syncSig,
                pushedTaskUpdatedAt = pushedUpdated,
                remoteUpdatedMillis = remoteUpdated
            )
        }

        fun parseRfc3339Millis(raw: String): Long? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return null
            return runCatching { Instant.parse(trimmed).toEpochMilli() }.getOrNull()
                ?: runCatching { OffsetDateTime.parse(trimmed).toInstant().toEpochMilli() }.getOrNull()
        }

        private fun serializeEventBody(desired: GoogleCalendarDesiredEvent, includeId: Boolean): String {
            val zone = runCatching { ZoneId.of(desired.timeZoneId) }.getOrElse { ZoneId.systemDefault() }
            val obj = buildJsonObject {
                if (includeId) {
                    put("id", desired.eventId)
                }
                put("status", "confirmed")
                put("summary", desired.summary)
                put("description", desired.descriptionText)
                putJsonObject("start") {
                    if (desired.isAllDay) {
                        put("date", desired.startDateYmd ?: "1970-01-01")
                    } else {
                        val dt = Instant.ofEpochMilli(desired.startEpochMillis ?: 0L)
                            .atZone(zone)
                            .format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)
                        put("dateTime", dt)
                        put("timeZone", desired.timeZoneId)
                    }
                }
                putJsonObject("end") {
                    if (desired.isAllDay) {
                        put("date", desired.endExclusiveDateYmd ?: "1970-01-02")
                    } else {
                        val dt = Instant.ofEpochMilli(desired.endEpochMillis ?: 0L)
                            .atZone(zone)
                            .format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)
                        put("dateTime", dt)
                        put("timeZone", desired.timeZoneId)
                    }
                }
                putJsonObject("extendedProperties") {
                    putJsonObject("private") {
                        put("thingsbookTaskId", desired.taskId)
                        put("thingsbookKind", desired.kind)
                        put("thingsbookFp", desired.scheduleFingerprint)
                        put("thingsbookSyncSig", desired.syncSignature)
                        put("thingsbookUpdatedAt", desired.taskUpdatedAt.toString())
                    }
                }
            }
            return jsonCodec.encodeToString(JsonObject.serializer(), obj)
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

        private fun parseQueryParams(rawQuery: String): Map<String, String> {
            if (rawQuery.isBlank()) return emptyMap()
            return rawQuery.split("&").mapNotNull { pair ->
                val idx = pair.indexOf('=')
                if (idx <= 0) return@mapNotNull null
                val k = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
                val v = URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
                k to v
            }.toMap()
        }

        private fun encodeUrlSegment(raw: String): String =
            URLEncoder.encode(raw, "UTF-8").replace("+", "%20").replace("%40", "@")

        private fun buildAuthorizationUrl(
            clientId: String,
            redirectUri: String,
            state: String,
            codeChallenge: String
        ): String {
            val query = listOf(
                "client_id" to clientId,
                "redirect_uri" to redirectUri,
                "response_type" to "code",
                "scope" to OAUTH_SCOPE,
                "access_type" to "offline",
                "prompt" to "consent",
                "state" to state,
                "code_challenge" to codeChallenge,
                "code_challenge_method" to "S256"
            ).joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
            return "https://accounts.google.com/o/oauth2/v2/auth?$query"
        }

        private fun extractErrorDetail(rawBody: String): String {
            if (rawBody.isBlank()) return "empty response"
            return runCatching {
                val obj = jsonCodec.parseToJsonElement(rawBody).jsonObject
                obj["error"]?.jsonObject?.get("message")?.jsonPrimitive?.contentOrNull
                    ?: obj["error_description"]?.jsonPrimitive?.contentOrNull
                    ?: rawBody.take(180)
            }.getOrElse { rawBody.take(180) }
        }
    }
}
