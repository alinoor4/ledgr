package pk.edu.comsats.ledgr

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Bundle
import android.provider.Telephony
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
}
