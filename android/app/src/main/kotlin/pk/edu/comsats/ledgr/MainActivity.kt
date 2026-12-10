package pk.edu.comsats.ledgr

import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import org.json.JSONException
import org.json.JSONObject

class MainActivity : FlutterFragmentActivity() {   // local_auth needs a FragmentActivity

    private val debuggable get() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    // Text another app shared with LEDGR (an emailed receipt), kept until Dart takes it.
    private var share: Map<String, String>? = null

    // The SMS queries run here: LEDGR syncs every time it is opened, and a big inbox is slow on this phone.
    private val worker = Executors.newSingleThreadExecutor()

    // Tells Dart (on the main thread) that the listener queued a notification, so it is imported at once.
    private val tellDart: () -> Unit = {
        runOnUiThread { channel?.invokeMethod("queued", null) }
    }
    private var channel: MethodChannel? = null

    // Restore's file picker. Registered up front, as Android requires, and `picking` is who gets the answer.
    private var picking: MethodChannel.Result? = null
    private val picker = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val result = picking ?: return@registerForActivityResult
        picking = null
        if (uri == null) result.success(null) else background(result) { copyToCache(uri) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Release only: FLAG_SECURE also blacks out screenshots, recordings and screen mirroring.
        if (!debuggable) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        keepShare(intent)
    }

    override fun onDestroy() {
        if (onQueued === tellDart) onQueued = null // a newer instance may have taken over already
        worker.shutdown()
        super.onDestroy()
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
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ledgr/native")
        onQueued = tellDart
        channel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "readSms" -> {
                    val afterMs = call.argument<Number>("afterMs")!!.toLong()
                    val senders = call.argument<List<String>>("senders")!!
                    background(result) { readSms(afterMs, senders) }
                }
                "newSenders" -> {
                    val afterMs = call.argument<Number>("afterMs")!!.toLong()
                    val known = call.argument<List<String>>("known")!!
                    background(result) { newSenders(afterMs, known) }
                }
                "takeShare" -> { result.success(share); share = null }
                "notifAccess" -> result.success(notifAccess())
                "openNotifAccess" -> {
                    startActivity(Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS"))
                    result.success(null)
                }
                "readNotifs" -> result.success(readNotifs())
                "ackNotifs" -> {
                    ackNotifs(call.argument<Number>("count")!!.toInt())
                    result.success(null)
                }
                "scheduleReminder" -> {
                    Reminder.set(this, call.argument<Boolean>("on")!!)
                    result.success(null)
                }
                "pickBackup" -> {
                    picking?.success(null) // a second tap: only the newest asker gets the file
                    picking = result
                    picker.launch(arrayOf("*/*")) // a .ledgr file has no type of its own
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (onQueued === tellDart) onQueued = null
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // Runs [work] on the worker thread and answers on the main thread, where a channel reply has to be sent.
    // The SMS queries and the picked backup go through here; the notification queue file stays on the main
    // thread because NotifListener appends to it without a lock (see queue()).
    private fun background(result: MethodChannel.Result, work: () -> Any?) = worker.execute {
        try {
            val answer = work()
            runOnUiThread { result.success(answer) }
        } catch (e: Exception) {
            runOnUiThread { result.error("native", e.message, null) }
        }
    }

    // A copy of the picked file where SQLite can open it (a content:// URI has no path). Dart deletes it. Capped, so
    // that a video picked by mistake can't fill the storage the ledger itself writes to.
    private fun copyToCache(uri: Uri): String {
        val copy = File(cacheDir, "restore.ledgr")
        try {
            contentResolver.openInputStream(uri)!!.use { input ->
                copy.outputStream().use { out ->
                    val chunk = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val n = input.read(chunk)
                        if (n < 0) break
                        total += n
                        if (total > MAX_BACKUP_BYTES) throw IOException("That file is too big to be a LEDGR backup.")
                        out.write(chunk, 0, n)
                    }
                }
            }
        } catch (e: Exception) {
            copy.delete() // Dart never learns the path of a copy that failed
            throw e
        }
        return copy.path
    }

    // Wallet SMS newer than afterMs, oldest first. The sender filter runs inside Android's
    // query, so other messages never reach LEDGR.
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

    // Whether the user has switched LEDGR on under Android's notification access.
    private fun notifAccess(): Boolean =
        Settings.Secure.getString(contentResolver, "enabled_notification_listeners")
            ?.split(":")?.any { ComponentName.unflattenFromString(it)?.packageName == packageName } == true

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

    // The queued wallet notifications, oldest first: one entry per line of the queue file, so
    // ackNotifs(n) can drop exactly the n lines handed over. A line that doesn't parse comes back as
    // an empty map, which Dart skips; it must not block the lines behind it.
    private fun readNotifs(): List<Map<String, Any?>> {
        val file = NotifListener.queueFile(this)
        if (!file.exists()) return emptyList()
        return file.readLines().map { line ->
            try {
                val o = JSONObject(line)
                // "screen" only on lines queued before the screen reader was removed (Dec 8); no template reads those.
                mapOf("source" to o.optString("source", "notif"),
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

    companion object {
        private const val MAX_BACKUP_BYTES = 50L * 1024 * 1024 // a ledger is well under 1 MB today

        // NotifListener calls this after it queues a notification: null unless a LEDGR window is open.
        @Volatile var onQueued: (() -> Unit)? = null
    }
}
