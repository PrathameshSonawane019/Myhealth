package de.sonawane.transformation

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

class HydrationReminder : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (minute(context) == null || context.packageName.endsWith(".fixtures")) return
        if (intent.action == alarmAction) {
            val now = System.currentTimeMillis()
            val settings = settings(context)
            val scheduled = settings.getLong("scheduled", 0)
            val recent = settings.getLong("lastDrink", 0)
            if (now - scheduled in 0L..oneHour && now - recent !in 0L..recentWindow) {
                notify(context)
            }
        }
        schedule(context)
    }

    private fun notify(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        manager.createNotificationChannel(
            NotificationChannel(channel, "Hydration", NotificationManager.IMPORTANCE_DEFAULT)
        )
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        manager.notify(241, Notification.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_water_reminder)
            .setContentTitle("Hydration reminder")
            .setContentText("Open Transformation to log a drink.")
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }

    companion object {
        private val berlin = ZoneId.of("Europe/Berlin")
        private const val alarmAction = "de.sonawane.transformation.HYDRATION_REMINDER"
        private const val channel = "hydration"
        private const val oneHour = 3_600_000L
        private const val recentWindow = 90 * 60_000L

        private fun settings(context: Context) =
            context.getSharedPreferences("hydration_reminder", Context.MODE_PRIVATE)

        fun minute(context: Context): Int? =
            settings(context).getInt("minute", -1).takeIf { it in 0..1439 }

        fun setMinute(context: Context, minute: Int?) {
            settings(context).edit().putInt("minute", minute ?: -1).apply()
            schedule(context)
        }

        fun setLastDrink(context: Context, millis: Long) {
            settings(context).edit().putLong("lastDrink", millis).apply()
        }

        private fun schedule(context: Context) {
            val manager = context.getSystemService(AlarmManager::class.java)
            val intent = Intent(context, HydrationReminder::class.java).setAction(alarmAction)
            val alarm = PendingIntent.getBroadcast(
                context, 241, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            manager.cancel(alarm)
            val minute = minute(context) ?: return
            val now = ZonedDateTime.now(berlin)
            fun atTime(day: LocalDate) = day.atStartOfDay().plusMinutes(minute.toLong()).atZone(berlin)
            val today = atTime(now.toLocalDate())
            val next = if (today.isAfter(now)) today else atTime(now.toLocalDate().plusDays(1))
            val millis = next.toInstant().toEpochMilli()
            settings(context).edit().putLong("scheduled", millis).apply()
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, alarm)
        }
    }
}
