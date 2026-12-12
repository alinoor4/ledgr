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
 * The daily reminder (Preferences): a notification between 9 and 9:15 PM, with no figures in it. The ledger keeps the
 * setting and Dart calls set(); the copy kept here is for after a reboot, which drops every alarm. Each ring arms the
 * next one, because a repeating alarm may arrive almost a day late.
 * shortcut: one fixed time, later if the phone is dozing, and a ring the phone swallows ends the chain until LEDGR is
 * opened again; an exact alarm (one more permission) or a time picker if that matters.
 */
class Reminder : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val on = prefs(context).getBoolean(ON, false)
        if (on && intent.action != Intent.ACTION_BOOT_COMPLETED) show(context)
        set(context, on)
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

        /** Arms the alarm for the next 9 PM, or cancels it. */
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
            alarms.setWindow(AlarmManager.RTC_WAKEUP, next.timeInMillis, AlarmManager.INTERVAL_FIFTEEN_MINUTES, ring)
        }
    }
}
