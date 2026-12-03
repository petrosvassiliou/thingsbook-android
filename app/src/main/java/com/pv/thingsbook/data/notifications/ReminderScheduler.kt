package com.pv.thingsbook.data.notifications

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.pv.thingsbook.MainActivity
import com.pv.thingsbook.R
import com.pv.thingsbook.data.repository.ThingsRepository
import com.pv.thingsbook.domain.model.TaskStatus
import com.pv.thingsbook.domain.util.runCatchingCancellable
import dagger.hilt.android.AndroidEntryPoint
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import javax.inject.Inject
import javax.inject.Singleton

enum class FocusNotificationCommand {
    TOGGLE_PAUSE,
    PLUS_FIVE_MINUTES,
    COMPLETE_TASK,
    STOP
}

object FocusNotificationActionBus {
    private val _commands = MutableSharedFlow<FocusNotificationCommand>(extraBufferCapacity = 8)
    val commands: SharedFlow<FocusNotificationCommand> = _commands.asSharedFlow()

    fun tryEmit(command: FocusNotificationCommand): Boolean = _commands.tryEmit(command)
}

data class DailyDigestConfig(
    val enabled: Boolean,
    val hour: Int,
    val minute: Int
)

@Singleton
class ReminderScheduler @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val alarmManager: AlarmManager? =
        context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun getDailyDigestConfig(): DailyDigestConfig {
        return DailyDigestConfig(
            enabled = prefs.getBoolean(KEY_DAILY_ENABLED, true),
            hour = prefs.getInt(KEY_DAILY_HOUR, 8).coerceIn(0, 23),
            minute = prefs.getInt(KEY_DAILY_MINUTE, 30).coerceIn(0, 59)
        )
    }

    fun updateDailyDigestSchedule(enabled: Boolean, hour: Int, minute: Int) {
        val safeHour = hour.coerceIn(0, 23)
        val safeMinute = minute.coerceIn(0, 59)
        prefs.edit()
            .putBoolean(KEY_DAILY_ENABLED, enabled)
            .putInt(KEY_DAILY_HOUR, safeHour)
            .putInt(KEY_DAILY_MINUTE, safeMinute)
            .apply()

        if (enabled) {
            scheduleNextDailyDigestAlarm(safeHour, safeMinute)
        } else {
            cancelDailyDigestAlarm()
        }
    }

    fun ensureDailyDigestScheduledIfEnabled() {
        val cfg = getDailyDigestConfig()
        if (cfg.enabled) {
            scheduleNextDailyDigestAlarm(cfg.hour, cfg.minute)
        }
    }

    private fun scheduleAlarmSafely(am: AlarmManager, triggerAtMillis: Long, pendingIntent: PendingIntent) {
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
        if (canExact) {
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
            } catch (se: SecurityException) {
                Log.w("ReminderScheduler", "Exact alarm permission revoked dynamically, falling back to inexact", se)
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
            }
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
        }
    }

    fun scheduleNextDailyDigestAlarm(hour: Int, minute: Int) = runCatching {
        val am = alarmManager ?: return@runCatching
        val safeHour = hour.coerceIn(0, 23)
        val safeMinute = minute.coerceIn(0, 59)
        val zone = ZoneId.systemDefault()
        val now = LocalDateTime.now(zone)
        var nextRun = LocalDateTime.of(now.toLocalDate(), LocalTime.of(safeHour, safeMinute))
        if (!nextRun.isAfter(now)) {
            nextRun = nextRun.plusDays(1)
        }
        val triggerAtMillis = nextRun.atZone(zone).toInstant().toEpochMilli()

        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ReminderReceiver.ACTION_SHOW_DAILY_DIGEST
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            DAILY_DIGEST_REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        scheduleAlarmSafely(am, triggerAtMillis, pendingIntent)
    }.onFailure { err ->
        Log.w("ReminderScheduler", "Failed to schedule daily digest alarm", err)
    }

    fun cancelDailyDigestAlarm() = runCatching {
        val am = alarmManager ?: return@runCatching
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ReminderReceiver.ACTION_SHOW_DAILY_DIGEST
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            DAILY_DIGEST_REQUEST_CODE,
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (pendingIntent != null) {
            am.cancel(pendingIntent)
            pendingIntent.cancel()
        }
    }

    fun triggerDailyDigestNotificationNow() = runCatching {
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ReminderReceiver.ACTION_SHOW_DAILY_DIGEST
            putExtra(ReminderReceiver.EXTRA_IS_MANUAL_TEST, true)
        }
        context.sendBroadcast(intent)
    }

    fun scheduleExactReminder(taskId: String, taskTitle: String, triggerAtMillis: Long) = runCatching {
        val am = alarmManager ?: return@runCatching
        if (taskId.isBlank() || triggerAtMillis <= System.currentTimeMillis()) return@runCatching

        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ReminderReceiver.ACTION_SHOW_REMINDER
            data = Uri.parse("thingsbook://reminder/$taskId")
            putExtra(ReminderReceiver.EXTRA_TASK_ID, taskId)
            putExtra(ReminderReceiver.EXTRA_TASK_TITLE, taskTitle)
        }

        val pendingIntent = PendingIntent.getBroadcast(
            context,
            taskId.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        scheduleAlarmSafely(am, triggerAtMillis, pendingIntent)
    }.onFailure { err ->
        Log.w("ReminderScheduler", "Failed to schedule task reminder for $taskId", err)
    }

    fun cancelReminder(taskId: String) = runCatching {
        val am = alarmManager ?: return@runCatching
        if (taskId.isBlank()) return@runCatching
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ReminderReceiver.ACTION_SHOW_REMINDER
            data = Uri.parse("thingsbook://reminder/$taskId")
        }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            taskId.hashCode(),
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (pendingIntent != null) {
            am.cancel(pendingIntent)
            pendingIntent.cancel()
        }
    }

    private fun canPostNotifications(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return false
        }
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    fun showOrUpdateFocusTimerNotification(
        taskId: String,
        taskTitle: String,
        remainingSeconds: Int,
        isPaused: Boolean,
        totalSeconds: Int = remainingSeconds,
        isBreakMode: Boolean = false
    ) = runCatching {
        if (!canPostNotifications()) return@runCatching
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return@runCatching
        val channel = NotificationChannel(
            FOCUS_CHANNEL_ID,
            context.getString(R.string.focus_timer_active_label),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            setSound(null, null)
            enableVibration(false)
        }
        nm.createNotificationChannel(channel)

        val safeRem = remainingSeconds.coerceAtLeast(0)
        val safeTotal = maxOf(1, totalSeconds, safeRem)
        val mins = safeRem / 60
        val secs = safeRem % 60
        val formattedTime = String.format(java.util.Locale.US, "%02d:%02d", mins, secs)
        val activeLabel = context.getString(
            if (isBreakMode) R.string.v32_zen_break_active else R.string.focus_timer_active_label
        )
        val statusText = if (isPaused) {
            "$formattedTime • ${context.getString(R.string.focus_timer_pause)}"
        } else {
            "$formattedTime • $activeLabel"
        }

        val openAppIntent = PendingIntent.getActivity(
            context,
            FOCUS_NOTIFICATION_ID,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                data = Uri.parse("thingsbook://open_task/$taskId")
                putExtra(com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.EXTRA_TASK_ID, taskId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val togglePauseIntent = PendingIntent.getBroadcast(
            context,
            FOCUS_NOTIFICATION_ID + 10,
            Intent(context, ReminderReceiver::class.java).apply {
                action = ReminderReceiver.ACTION_FOCUS_TOGGLE_PAUSE
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val plusFiveIntent = PendingIntent.getBroadcast(
            context,
            FOCUS_NOTIFICATION_ID + 11,
            Intent(context, ReminderReceiver::class.java).apply {
                action = ReminderReceiver.ACTION_FOCUS_PLUS_5M
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val thirdIntent = PendingIntent.getBroadcast(
            context,
            FOCUS_NOTIFICATION_ID + 12,
            Intent(context, ReminderReceiver::class.java).apply {
                action = if (isBreakMode || taskId.isBlank()) {
                    ReminderReceiver.ACTION_FOCUS_STOP
                } else {
                    ReminderReceiver.ACTION_FOCUS_COMPLETE
                }
                putExtra(ReminderReceiver.EXTRA_TASK_ID, taskId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val pauseBtnTitle = context.getString(
            if (isPaused) R.string.v39_focus_action_resume else R.string.focus_timer_pause
        )
        val thirdBtnTitle = context.getString(
            if (isBreakMode || taskId.isBlank()) R.string.v39_focus_action_stop else R.string.action_complete
        )

        val builder = NotificationCompat.Builder(context, FOCUS_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification_thingsbook)
            .setContentTitle(taskTitle.ifBlank { context.getString(R.string.entity_todo) })
            .setContentText(statusText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setProgress(safeTotal, (safeTotal - safeRem).coerceAtLeast(0), false)
            .setContentIntent(openAppIntent)
            .addAction(
                if (isPaused) android.R.drawable.ic_media_play else android.R.drawable.ic_media_pause,
                pauseBtnTitle,
                togglePauseIntent
            )
            .addAction(
                android.R.drawable.ic_input_add,
                context.getString(R.string.v39_focus_action_plus_5m),
                plusFiveIntent
            )
            .addAction(
                android.R.drawable.checkbox_on_background,
                thirdBtnTitle,
                thirdIntent
            )

        if (!isPaused) {
            builder
                .setWhen(System.currentTimeMillis() + safeRem * 1_000L)
                .setShowWhen(true)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
        } else {
            builder.setShowWhen(false)
        }

        nm.notify(FOCUS_NOTIFICATION_ID, builder.build())
    }

    fun showFocusTimerFinishedNotification(taskId: String, taskTitle: String) = runCatching {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return@runCatching
        nm.cancel(FOCUS_NOTIFICATION_ID)
        if (!canPostNotifications()) return@runCatching

        val exactChannel = NotificationChannel(
            ReminderReceiver.CHANNEL_ID,
            context.getString(R.string.action_reminder),
            NotificationManager.IMPORTANCE_HIGH
        )
        nm.createNotificationChannel(exactChannel)

        val openAppIntent = PendingIntent.getActivity(
            context,
            FOCUS_FINISHED_NOTIFICATION_ID,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                data = Uri.parse("thingsbook://open_task/$taskId")
                putExtra(com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.EXTRA_TASK_ID, taskId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val completeIntent = PendingIntent.getBroadcast(
            context,
            (taskId + "_focus_complete").hashCode(),
            Intent(context, ReminderReceiver::class.java).apply {
                action = ReminderReceiver.ACTION_COMPLETE_TASK
                data = Uri.parse("thingsbook://complete/$taskId")
                putExtra(ReminderReceiver.EXTRA_TASK_ID, taskId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, ReminderReceiver.CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification_thingsbook)
            .setContentTitle(context.getString(R.string.focus_timer_finished_title))
            .setContentText(taskTitle.ifBlank { context.getString(R.string.entity_todo) })
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent)
            .addAction(
                android.R.drawable.checkbox_on_background,
                context.getString(R.string.action_complete),
                completeIntent
            )
            .build()

        nm.notify(FOCUS_FINISHED_NOTIFICATION_ID, notification)
    }

    fun cancelFocusTimerNotification() = runCatching {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return@runCatching
        nm.cancel(FOCUS_NOTIFICATION_ID)
    }

    companion object {
        private const val PREFS_NAME = "thingsbook_notification_prefs"
        private const val KEY_DAILY_ENABLED = "daily_digest_enabled"
        private const val KEY_DAILY_HOUR = "daily_digest_hour"
        private const val KEY_DAILY_MINUTE = "daily_digest_minute"
        private const val DAILY_DIGEST_REQUEST_CODE = 777001
        private const val FOCUS_CHANNEL_ID = "thingsbook_focus_timer"
        private const val FOCUS_NOTIFICATION_ID = 888002
        private const val FOCUS_FINISHED_NOTIFICATION_ID = 888003
    }
}

@AndroidEntryPoint
class ReminderReceiver : BroadcastReceiver() {

    @Inject
    lateinit var repository: ThingsRepository

    @Inject
    lateinit var reminderScheduler: ReminderScheduler

    private val exceptionHandler = CoroutineExceptionHandler { _, err ->
        Log.w("ReminderReceiver", "Unhandled exception in ReminderReceiver scope", err)
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO + exceptionHandler)

    private fun canPostNotifications(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return false
        }
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    override fun onReceive(context: Context, intent: Intent) {
        val notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> {
                reminderScheduler.ensureDailyDigestScheduledIfEnabled()
                val pendingResult = goAsync()
                scope.launch {
                    try {
                        runCatchingCancellable {
                            repository.rescheduleAllOpenTaskReminders()
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_SHOW_DAILY_DIGEST -> {
                val isManualTest = intent.getBooleanExtra(EXTRA_IS_MANUAL_TEST, false)
                if (!isManualTest) {
                    reminderScheduler.ensureDailyDigestScheduledIfEnabled()
                }
                if (!canPostNotifications(context)) return

                val pendingResult = goAsync()
                scope.launch {
                    try {
                        ensureChannels(context, notificationManager)
                        val activeTitles = runCatchingCancellable { repository.getOpenActiveTasksForToday() }
                            .getOrDefault(emptyList())

                        val openAppIntent = PendingIntent.getActivity(
                            context,
                            DAILY_NOTIFICATION_ID,
                            Intent(context, MainActivity::class.java),
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )

                        val title = if (activeTitles.isNotEmpty()) {
                            context.getString(R.string.notifications_daily_digest_header, activeTitles.size)
                        } else {
                            context.getString(R.string.notifications_daily_digest_channel)
                        }

                        val bodySummary = if (activeTitles.isNotEmpty()) {
                            activeTitles.joinToString(separator = "\n") { "• $it" }
                        } else {
                            context.getString(R.string.notifications_daily_digest_empty)
                        }

                        val inboxStyle = NotificationCompat.InboxStyle().setBigContentTitle(title)
                        if (activeTitles.isEmpty()) {
                            inboxStyle.addLine(bodySummary)
                        } else {
                            activeTitles.take(7).forEach { inboxStyle.addLine("• $it") }
                        }

                        val notification = NotificationCompat.Builder(context, DAILY_CHANNEL_ID)
                            .setSmallIcon(R.drawable.ic_notification_thingsbook)
                            .setContentTitle(title)
                            .setContentText(
                                activeTitles.firstOrNull()
                                    ?: context.getString(R.string.notifications_daily_digest_empty)
                            )
                            .setStyle(inboxStyle)
                            .setPriority(NotificationCompat.PRIORITY_HIGH)
                            .setAutoCancel(true)
                            .setContentIntent(openAppIntent)
                            .build()

                        runCatching {
                            notificationManager.notify(DAILY_NOTIFICATION_ID, notification)
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_SHOW_REMINDER -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID)?.takeIf { it.isNotBlank() } ?: return
                if (!canPostNotifications(context)) return

                val fallbackTitle = intent.getStringExtra(EXTRA_TASK_TITLE)
                    ?.takeIf { it.isNotBlank() }
                    ?: context.getString(R.string.entity_todo)

                val pendingResult = goAsync()
                scope.launch {
                    try {
                        val dbTask = repository.getTaskEntityById(taskId)
                        if (dbTask != null && (dbTask.isDeleted || dbTask.status != TaskStatus.OPEN)) {
                            return@launch
                        }
                        val resolvedTitle = dbTask?.title?.takeIf { it.isNotBlank() } ?: fallbackTitle
                        ensureChannels(context, notificationManager)

                        val openAppIntent = PendingIntent.getActivity(
                            context,
                            taskId.hashCode(),
                            Intent(context, MainActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                                data = Uri.parse("thingsbook://open_task/$taskId")
                                putExtra(com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.EXTRA_TASK_ID, taskId)
                            },
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )

                        val completeIntent = PendingIntent.getBroadcast(
                            context,
                            (taskId + "_complete").hashCode(),
                            Intent(context, ReminderReceiver::class.java).apply {
                                action = ACTION_COMPLETE_TASK
                                data = Uri.parse("thingsbook://complete/$taskId")
                                putExtra(EXTRA_TASK_ID, taskId)
                            },
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )

                        val snooze1hIntent = PendingIntent.getBroadcast(
                            context,
                            (taskId + "_snooze1h").hashCode(),
                            Intent(context, ReminderReceiver::class.java).apply {
                                action = ACTION_SNOOZE_1H
                                data = Uri.parse("thingsbook://snooze1h/$taskId")
                                putExtra(EXTRA_TASK_ID, taskId)
                            },
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )

                        val tomorrowIntent = PendingIntent.getBroadcast(
                            context,
                            (taskId + "_tomorrow").hashCode(),
                            Intent(context, ReminderReceiver::class.java).apply {
                                action = ACTION_DEFER_TOMORROW
                                data = Uri.parse("thingsbook://tomorrow/$taskId")
                                putExtra(EXTRA_TASK_ID, taskId)
                            },
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )

                        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                            .setSmallIcon(R.drawable.ic_notification_thingsbook)
                            .setContentTitle(resolvedTitle)
                            .setContentText(context.getString(R.string.action_reminder))
                            .setPriority(NotificationCompat.PRIORITY_HIGH)
                            .setAutoCancel(true)
                            .setContentIntent(openAppIntent)
                            .addAction(
                                android.R.drawable.checkbox_on_background,
                                context.getString(R.string.action_complete),
                                completeIntent
                            )
                            .addAction(
                                android.R.drawable.ic_menu_recent_history,
                                context.getString(R.string.notification_snooze_1h),
                                snooze1hIntent
                            )
                            .addAction(
                                android.R.drawable.ic_menu_my_calendar,
                                context.getString(R.string.date_tomorrow),
                                tomorrowIntent
                            )
                            .build()

                        runCatching {
                            notificationManager.notify(taskId.hashCode(), notification)
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_COMPLETE_TASK -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID)?.takeIf { it.isNotBlank() } ?: return
                runCatching {
                    notificationManager.cancel(taskId.hashCode())
                    notificationManager.cancel(888003)
                }
                val appCtx = context.applicationContext
                val pendingResult = goAsync()
                scope.launch {
                    try {
                        runCatchingCancellable {
                            repository.updateTaskStatus(taskId, TaskStatus.COMPLETED)
                            com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.refreshAllWidgetsSync(appCtx)
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_SNOOZE_1H -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID)?.takeIf { it.isNotBlank() } ?: return
                runCatching { notificationManager.cancel(taskId.hashCode()) }
                val appCtx = context.applicationContext
                val pendingResult = goAsync()
                scope.launch {
                    try {
                        runCatchingCancellable {
                            repository.snoozeTaskReminder(taskId, 60)
                            com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.refreshAllWidgetsSync(appCtx)
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_DEFER_TOMORROW -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID)?.takeIf { it.isNotBlank() } ?: return
                runCatching { notificationManager.cancel(taskId.hashCode()) }
                val appCtx = context.applicationContext
                val pendingResult = goAsync()
                scope.launch {
                    try {
                        runCatchingCancellable {
                            repository.deferTaskToTomorrow(taskId)
                            com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.refreshAllWidgetsSync(appCtx)
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_DEFER_THIS_EVENING -> {
                val taskId = intent.getStringExtra(EXTRA_TASK_ID)?.takeIf { it.isNotBlank() } ?: return
                runCatching { notificationManager.cancel(taskId.hashCode()) }
                val appCtx = context.applicationContext
                val pendingResult = goAsync()
                scope.launch {
                    try {
                        runCatchingCancellable {
                            repository.deferTaskToThisEvening(taskId)
                            com.pv.thingsbook.ui.widget.ThingsbookWidgetProvider.refreshAllWidgetsSync(appCtx)
                        }
                    } finally {
                        pendingResult.finish()
                    }
                }
            }

            ACTION_FOCUS_TOGGLE_PAUSE -> {
                FocusNotificationActionBus.tryEmit(FocusNotificationCommand.TOGGLE_PAUSE)
            }

            ACTION_FOCUS_PLUS_5M -> {
                FocusNotificationActionBus.tryEmit(FocusNotificationCommand.PLUS_FIVE_MINUTES)
            }

            ACTION_FOCUS_STOP -> {
                reminderScheduler.cancelFocusTimerNotification()
                FocusNotificationActionBus.tryEmit(FocusNotificationCommand.STOP)
            }

            ACTION_FOCUS_COMPLETE -> {
                reminderScheduler.cancelFocusTimerNotification()
                FocusNotificationActionBus.tryEmit(FocusNotificationCommand.COMPLETE_TASK)
            }
        }
    }

    private fun ensureChannels(context: Context, manager: NotificationManager) {
        val exactChannel = NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.action_reminder),
            NotificationManager.IMPORTANCE_HIGH
        )
        val dailyChannel = NotificationChannel(
            DAILY_CHANNEL_ID,
            context.getString(R.string.notifications_daily_digest_channel),
            NotificationManager.IMPORTANCE_HIGH
        )
        manager.createNotificationChannel(exactChannel)
        manager.createNotificationChannel(dailyChannel)
    }

    companion object {
        const val CHANNEL_ID = "thingsbook_exact_reminders"
        const val DAILY_CHANNEL_ID = "thingsbook_daily_digest"
        const val DAILY_NOTIFICATION_ID = 888001
        const val ACTION_SHOW_REMINDER = "com.pv.thingsbook.ACTION_SHOW_REMINDER"
        const val ACTION_SHOW_DAILY_DIGEST = "com.pv.thingsbook.ACTION_SHOW_DAILY_DIGEST"
        const val ACTION_COMPLETE_TASK = "com.pv.thingsbook.ACTION_COMPLETE_TASK"
        const val ACTION_SNOOZE_1H = "com.pv.thingsbook.ACTION_SNOOZE_1H"
        const val ACTION_DEFER_TOMORROW = "com.pv.thingsbook.ACTION_DEFER_TOMORROW"
        const val ACTION_DEFER_THIS_EVENING = "com.pv.thingsbook.ACTION_DEFER_THIS_EVENING"
        const val ACTION_FOCUS_TOGGLE_PAUSE = "com.pv.thingsbook.ACTION_FOCUS_TOGGLE_PAUSE"
        const val ACTION_FOCUS_PLUS_5M = "com.pv.thingsbook.ACTION_FOCUS_PLUS_5M"
        const val ACTION_FOCUS_COMPLETE = "com.pv.thingsbook.ACTION_FOCUS_COMPLETE"
        const val ACTION_FOCUS_STOP = "com.pv.thingsbook.ACTION_FOCUS_STOP"
        const val EXTRA_TASK_ID = "extra_task_id"
        const val EXTRA_TASK_TITLE = "extra_task_title"
        const val EXTRA_IS_MANUAL_TEST = "extra_is_manual_test"
    }
}
