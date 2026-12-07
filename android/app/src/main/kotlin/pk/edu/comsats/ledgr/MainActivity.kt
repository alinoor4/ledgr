package pk.edu.comsats.ledgr

import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Bundle
import android.provider.Settings
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import org.json.JSONException
import org.json.JSONObject

class MainActivity : FlutterFragmentActivity() {   // local_auth needs a FragmentActivity

    private val debuggable get() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    // Text another app shared with LEDGR (an emailed receipt), kept until Dart takes it.
    private var share: Map<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Release only: FLAG_SECURE also blacks out screenshots, recordings and screen mirroring.
        if (!debuggable) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        keepShare(intent)
    }

    // launchMode singleTask: a share into the running app arrives here, not in a second instance.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        keepShare(intent)
    }

    override fun onResume() {
        super.onResume()
        reconnectListener()
    }

    // The text of a plain-text share, and its subject when the sender gave one.
    private fun keepShare(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND || intent.type != "text/plain") return
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() ?: return
        val subject = intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString()
        share = if (subject == null) mapOf("text" to text) else mapOf("text" to text, "subject" to subject)
        intent.action = null // a recreated activity must not hand the same text over again
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ledgr/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "readSms" -> result.success(readSms(
                        call.argument<Number>("afterMs")!!.toLong(),
                        call.argument<List<String>>("senders")!!))
                    "newSenders" -> result.success(newSenders(
                        call.argument<Number>("afterMs")!!.toLong(),
                        call.argument<List<String>>("known")!!))
                    "takeShare" -> { result.success(share); share = null }
                    "notifAccess" -> result.success(notifAccess())
                    "openNotifAccess" -> {
                        startActivity(Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS"))
                        result.success(null)
                    }
                    "screenAccess" -> result.success(allowed(Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES))
                    "openScreenAccess" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(null)
                    }
                    "readNotifs" -> result.success(readNotifs())
                    "ackNotifs" -> {
                        ackNotifs(call.argument<Number>("count")!!.toInt())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Wallet SMS newer than afterMs, oldest first. The sender filter runs inside Android's
    // query, so other messages never reach LEDGR.
    // shortcut: runs on the main thread; move it to a background thread if the 6-month import stutters.
    private fun readSms(afterMs: Long, senders: List<String>): List<Map<String, Any?>> {
        if (senders.isEmpty()) return emptyList()
        val where = "date > ? AND address IN (${senders.joinToString(",") { "?" }})"
        val args = arrayOf(afterMs.toString()) + senders
        val out = mutableListOf<Map<String, Any?>>()
        contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI, arrayOf("_id", "address", "body", "date"),
            where, args, "date ASC"
        )?.use { c ->
            while (c.moveToNext()) out += mapOf(
                "id" to c.getLong(0), "sender" to c.getString(1),
                "body" to c.getString(2), "date" to c.getLong(3))
        }
        return out
    }

    // Addresses outside `known` that sent a message about a transfer since afterMs: an amount ("Rs"
    // or "PKR") and a transfer word. The matching runs inside Android's query and only `address`
    // comes back, so no message text reaches LEDGR. The addresses go in as `?` arguments, never
    // into the SQL text. The patterns are constants: GLOB is case-sensitive, LIKE is not.
    private fun newSenders(afterMs: Long, known: List<String>): List<String> {
        val amount = "(body GLOB '*Rs[ .0-9]*' OR body GLOB '*PKR*')"
        val words = listOf("transfer", "received", "sent", "debited", "credited")
            .joinToString(" OR ") { "body LIKE '%$it%'" }
        val notKnown = if (known.isEmpty()) "" else " AND address NOT IN (${known.joinToString(",") { "?" }})"
        val out = linkedSetOf<String>()
        contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI, arrayOf("address"),
            "date > ?$notKnown AND $amount AND ($words)",
            arrayOf(afterMs.toString()) + known, null
        )?.use { c ->
            while (c.moveToNext()) c.getString(0)?.let { out += it }
        }
        return out.toList()
    }

    // Whether the user has switched LEDGR on in one of Android's lists: notification access or accessibility.
    private fun allowed(setting: String): Boolean =
        Settings.Secure.getString(contentResolver, setting)
            ?.split(":")?.any { ComponentName.unflattenFromString(it)?.packageName == packageName } == true

    private fun notifAccess() = allowed("enabled_notification_listeners")

    // Some phones (the Infinix: "AutoStart Limit") won't start a stopped LEDGR just to reconnect its listener,
    // so after an update or a kill it stays disconnected while access still says "on". LEDGR is running now, so
    // make Android try again: requestRebind is the documented call, and switching the component off and on is
    // the fallback, because it sends a package-changed broadcast and Android binds every allowed listener that
    // isn't bound. Both only bind what the user has allowed. DONT_KILL_APP is what stops the switch from killing
    // this process.
    private fun reconnectListener() {
        if (NotifListener.connected || !notifAccess()) return
        val listener = ComponentName(this, NotifListener::class.java)
        NotificationListenerService.requestRebind(listener)
        packageManager.setComponentEnabledSetting(
            listener, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
        packageManager.setComponentEnabledSetting(
            listener, PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, PackageManager.DONT_KILL_APP)
    }

    // The queued wallet notifications and screens, oldest first: one entry per line of the queue file, so
    // ackNotifs(n) can drop exactly the n lines handed over. A line that doesn't parse comes back as
    // an empty map, which Dart skips; it must not block the lines behind it.
    private fun readNotifs(): List<Map<String, Any?>> {
        val file = NotifListener.queueFile(this)
        if (!file.exists()) return emptyList()
        return file.readLines().map { line ->
            try {
                val o = JSONObject(line)
                mapOf("source" to o.optString("source", "notif"), // only ScreenReader writes one
                    "package" to o.getString("package"), "key" to o.getString("key"),
                    "time" to o.getLong("time"), "title" to o.getString("title"), "text" to o.getString("text"))
            } catch (e: JSONException) {
                emptyMap()
            }
        }
    }

    // Drops the first [count] lines, the ones Dart has stored; lines the listener added since stay.
    private fun ackNotifs(count: Int) {
        val file = NotifListener.queueFile(this)
        if (!file.exists()) return
        val tmp = File(file.path + ".tmp")
        tmp.writeText(file.readLines().drop(count).joinToString("") { "$it\n" })
        tmp.renameTo(file) // one step: a crash can't leave half a queue
    }
}
