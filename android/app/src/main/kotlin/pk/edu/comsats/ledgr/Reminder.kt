package pk.edu.comsats.ledgr

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import java.util.Calendar

/**
 * The daily reminder (Preferences): a notification at about 9 PM, with no figures in it. The ledger keeps the setting
 * and Dart calls set(); the copy kept here is for after a reboot, which drops every alarm.
 * shortcut: one fixed time and an inexact alarm, which Android may deliver late; add a time picker if anyone asks.
 */
class Reminder : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            set(context, prefs(context).getBoolean(ON, false))
        } else {
            show(context)
        }
    }

    private fun show(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Daily reminder", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        manager.notify(
            1,
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle("LEDGR")
                .setContentText("Spent cash today? Add it.")
                .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
                .setAutoCancel(true)
                .build(),
        )
    }

    companion object {
        private const val CHANNEL = "reminder"
        private const val ON = "on"
        private const val HOUR = 21

        private fun prefs(context: Context) = context.getSharedPreferences("reminder", Context.MODE_PRIVATE)

        /** Arms the alarm for the next 9 PM and every day after, or cancels it. */
        fun set(context: Context, on: Boolean) {
            prefs(context).edit().putBoolean(ON, on).apply()
            val alarms = context.getSystemService(AlarmManager::class.java)
            val ring = PendingIntent.getBroadcast(
                context, 0, Intent(context, Reminder::class.java), PendingIntent.FLAG_IMMUTABLE,
            )
            if (!on) {
                alarms.cancel(ring)
                return
            }
            val next = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, HOUR)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                if (timeInMillis <= System.currentTimeMillis()) add(Calendar.DAY_OF_YEAR, 1)
            }
            alarms.setInexactRepeating(AlarmManager.RTC_WAKEUP, next.timeInMillis, AlarmManager.INTERVAL_DAY, ring)
        }
    }
}
