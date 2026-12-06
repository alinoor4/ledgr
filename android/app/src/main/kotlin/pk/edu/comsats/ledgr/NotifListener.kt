package pk.edu.comsats.ledgr

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.io.File
import org.json.JSONObject

/**
 * Queues the title and text of the wallet apps' notifications, one JSON line each, for sync() to
 * drain (plan M4). Once the user allows it, Android hands this service every app's notifications,
 * so the package is checked first and nothing else is read from any other app's.
 */
class NotifListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName !in WALLET_APPS) return
        if ((sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return // repeats its children
        val extras = sbn.notification.extras
        val line = JSONObject()
            .put("package", sbn.packageName)
            .put("key", sbn.key)
            .put("time", sbn.postTime)
            .put("title", extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: "")
            // BIG_TEXT holds the whole message when the notification shows only its first line.
            .put("text", (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: "")
        // This callback and the method channel both run on the main thread, so the file needs no lock.
        queueFile(this).appendText("$line\n")
    }

    companion object {
        // shortcut: NayaPay only. SadaPay's package id isn't known yet (plan, Section 4); add it once seen.
        private val WALLET_APPS = setOf("com.nayapay.app")

        fun queueFile(context: Context) = File(context.filesDir, "notif_queue.jsonl")
    }
}
