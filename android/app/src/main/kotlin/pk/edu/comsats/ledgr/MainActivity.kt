package pk.edu.comsats.ledgr

import android.content.pm.ApplicationInfo
import android.os.Bundle
import android.provider.Telephony
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import org.json.JSONArray

class MainActivity : FlutterFragmentActivity() {   // local_auth needs a FragmentActivity

    private val debuggable get() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Release only: FLAG_SECURE also blacks out screenshots, recordings and screen mirroring.
        if (!debuggable) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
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
                    // M0 spike only: delete these two with lib/screens/sms_spike.dart once Meezan (8079)
                    // and the second phone are exported. Debug builds only, so a release build can't list senders.
                    "smsSenders" -> if (debuggable) result.success(smsSenders()) else result.notImplemented()
                    "dumpSms" -> if (!debuggable) result.notImplemented() else {
                        val sender = call.argument<String>("sender")!!
                        // App-specific external storage: other apps can't read it on Android 11+,
                        // and `adb pull` copies it byte for byte from any shell.
                        val file = File(getExternalFilesDir(null),
                            "sms_${sender.replace(Regex("[^A-Za-z0-9+]"), "_")}.json")
                        file.writeText(JSONArray(readSms(0, listOf(sender))).toString(2))
                        result.success(file.path)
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

    // Spike only: every sender address in the inbox with its message count, so you can copy each
    // wallet's exact address. Reads addresses, never bodies.
    private fun smsSenders(): Map<String, Int> {
        val counts = mutableMapOf<String, Int>()
        contentResolver.query(Telephony.Sms.Inbox.CONTENT_URI, arrayOf("address"), null, null, null)
            ?.use { c ->
                while (c.moveToNext()) {
                    val a = c.getString(0) ?: continue
                    counts[a] = (counts[a] ?: 0) + 1
                }
            }
        return counts
    }
}
