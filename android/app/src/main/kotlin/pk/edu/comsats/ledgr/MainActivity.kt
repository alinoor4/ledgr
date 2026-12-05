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

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Release only: FLAG_SECURE also blacks out screenshots, recordings and screen mirroring.
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ledgr/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "readSms" -> result.success(readSms(
                        call.argument<Number>("afterMs")!!.toLong(),
                        call.argument<List<String>>("senders")!!))
                    // M0 spike only: delete these two with lib/screens/sms_spike.dart in M2.
                    "smsSenders" -> result.success(smsSenders())
                    "dumpSms" -> {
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
