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
 * until the next sync. When Android connects it, it also queues the wallet notifications still in
 * the shade that were posted while it was down (catchUp).
 */
class NotifListener : NotificationListenerService() {

    // Whether Android has connected this service in this process: MainActivity asks (reconnectListener).
    override fun onListenerConnected() {
        connected = true
        catchUp()
    }

    override fun onListenerDisconnected() {
        connected = false
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName in WALLET_APPS) queue(sbn)
    }

    // The listener is down while the phone keeps LEDGR killed (plan M4), and a wallet notification posted then is
    // still in the shade unless the user cleared it. Queue those posted after the newest one queued, so none is queued
    // twice. The first run only marks the start: an older build may have queued what the shade holds.
    private fun catchUp() {
        val since = prefs().getLong(LAST_QUEUED, -1)
        if (since < 0) {
            remember(System.currentTimeMillis())
            return
        }
        activeNotifications
            ?.filter { it.packageName in WALLET_APPS && it.postTime > since } // the app first, as for a new one
            ?.sortedBy { it.postTime }
            ?.forEach(::queue)
    }

    private fun queue(sbn: StatusBarNotification) {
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
        remember(sbn.postTime)
        MainActivity.onQueued?.invoke() // an open app imports it now instead of at its next sync
    }

    private fun prefs() = getSharedPreferences("notif", MODE_PRIVATE)

    // commit, not apply: if LEDGR is killed right after, the next catch-up must not queue this one again.
    private fun remember(time: Long) {
        if (time > prefs().getLong(LAST_QUEUED, -1)) prefs().edit().putLong(LAST_QUEUED, time).commit()
    }

    companion object {
        private const val LAST_QUEUED = "lastQueued"

        @Volatile var connected = false
            private set

        // The 'notif' providers in parser.dart, kept in step by hand (this service runs without Dart; sync_test checks
        // that every one is here).
        private val WALLET_APPS = setOf(
            "com.nayapay.app",
            "com.techlogix.mobilinkcustomer",
            "com.ofss.tx.meezan",
            "invo8.meezan.mb",
            "com.mashreq.pakistan",
            "pk.com.telenor.phoenix",
            "com.sadapay.app",
            "pk.upaisa.com",
            "com.hbl.android.hblmobilebanking",
            "app.com.brd",
            "com.mcb.mcblive",
            "com.base.bankalfalah",
            "com.paysys.nbpdigital",
            "com.JSBL.bank",
            "com.alhabib.digitalapp",
            "com.avanza.ambitwizhmb",
            "com.scb.pk.bmw",
        )

        // A code written right next to its word ("OTP is 482913", "482913 is your OTP"), and nothing looser: a
        // payment that only warns "never share your OTP" must get through, because a drop leaves nothing to review.
        // shortcut: "OTP for Rs 500 is 482913" and other wordings get through to the review queue; sync_test.dart
        // runs this pattern, so keep it one raw string.
        private val ONE_TIME_CODE = Regex("""\b(?:otp|verification code|one[- ]time (?:password|pin|code))\b[\s:=-]{0,4}(?:(?:is|code|number)\b[\s:=-]{0,4})?\d{4,8}\b|\b\d{4,8}\s+(?:is|as)\s+(?:your|the)\s+(?:otp|verification code|one[- ]time (?:password|pin|code))\b""", RegexOption.IGNORE_CASE)

        fun queueFile(context: Context) = File(context.filesDir, "notif_queue.jsonl")
    }
}
