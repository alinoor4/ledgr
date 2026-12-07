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
 * so the package is checked first and nothing else is read from any other app's. One that carries
 * a one-time code (see ONE_TIME_CODE) is dropped before anything is written: the queue is plain text
 * until the next sync.
 */
class NotifListener : NotificationListenerService() {

    // Whether Android has connected this service in this process: MainActivity asks (reconnectListener).
    override fun onListenerConnected() {
        connected = true
    }

    override fun onListenerDisconnected() {
        connected = false
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName !in WALLET_APPS) return
        if ((sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return // repeats its children
        val extras = sbn.notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        // BIG_TEXT holds the whole message when the notification shows only its first line.
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""
        if (ONE_TIME_CODE.containsMatchIn("$title $text")) return
        val line = JSONObject()
            .put("package", sbn.packageName)
            .put("key", sbn.key)
            .put("time", sbn.postTime)
            .put("title", title)
            .put("text", text)
        // This callback and the method channel both run on the main thread, so the file needs no lock.
        queueFile(this).appendText("$line\n")
    }

    companion object {
        @Volatile var connected = false
            private set

        // The 'notif' providers in parser.dart (NayaPay, JazzCash, Meezan, Mashreq NEO), kept in step by hand: this
        // service runs without Dart. shortcut: SadaPay's package id isn't known yet (plan, Section 4); add it once seen.
        // ScreenReader reads these apps' screens, and res/xml/screen_reader.xml lists them again for Android.
        val WALLET_APPS = setOf(
            "com.nayapay.app",
            "com.techlogix.mobilinkcustomer",
            "com.ofss.tx.meezan",
            "com.mashreq.pakistan",
        )

        // A code written right next to its word ("OTP is 482913", "482913 is your OTP"), and nothing looser: a
        // payment that only warns "never share your OTP" must get through, because a drop leaves nothing to review.
        // shortcut: "OTP for Rs 500 is 482913" and other wordings get through to the review queue; sync_test.dart
        // runs this pattern, so keep it one raw string. ScreenReader drops a screen showing a code with it too.
        val ONE_TIME_CODE = Regex("""\b(?:otp|verification code|one[- ]time (?:password|pin|code))\b[\s:=-]{0,4}(?:(?:is|code|number)\b[\s:=-]{0,4})?\d{4,8}\b|\b\d{4,8}\s+(?:is|as)\s+(?:your|the)\s+(?:otp|verification code|one[- ]time (?:password|pin|code))\b""", RegexOption.IGNORE_CASE)

        fun queueFile(context: Context) = File(context.filesDir, "notif_queue.jsonl")
    }
}
