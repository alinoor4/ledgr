package pk.edu.comsats.ledgr

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

/**
 * Reads the NayaPay app's screen while the user has it open (plan M6) and queues a screen that reads like a
 * finished payment, marked "screen", in the notification queue for sync() to import; the screen outranks a text
 * or notification for the same payment. Android hands it NayaPay's windows only (packageNames in
 * res/xml/screen_reader.xml), and only once the user switches LEDGR on under Accessibility. Any other screen is
 * dropped here, before anything is written.
 */
class ScreenReader : AccessibilityService() {

    // One screen fires many events while it is shown, and its text can change as it loads, so an amount seen again
    // within a minute of its last sighting is the same payment. shortcut: two payments of the same amount within that
    // minute keep one screen (and the second one's notification is dropped against it); a real screen will show
    // whether a reference number on it can tell them apart.
    private var lastAmount = ""
    private var lastSeen = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        val root = rootInActiveWindow ?: return
        if (root.packageName?.toString() != NAYAPAY) return
        val text = mutableListOf<String>().also { collect(root, it) }.joinToString("\n").take(4000)
        if (!PAID.containsMatchIn(text) || NotifListener.ONE_TIME_CODE.containsMatchIn(text)) return
        val amount = RUPEES.find(text)?.groupValues?.get(1) ?: return
        val now = System.currentTimeMillis()
        val again = amount == lastAmount && now - lastSeen < 60_000
        lastAmount = amount
        lastSeen = now
        if (again) return
        val line = JSONObject()
            .put("source", "screen")
            .put("package", NAYAPAY)
            .put("key", "screen|${text.hashCode()}")
            .put("time", now)
            .put("title", "")
            .put("text", text)
        // Accessibility events, the listener and the method channel all run on the main thread: no lock needed.
        NotifListener.queueFile(this).appendText("$line\n")
    }

    // The text of every view on the screen, top to bottom.
    private fun collect(node: AccessibilityNodeInfo?, out: MutableList<String>) {
        if (node == null) return
        node.text?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { out += it }
        for (i in 0 until node.childCount) collect(node.getChild(i), out)
    }

    override fun onInterrupt() {}

    companion object {
        private const val NAYAPAY = "com.nayapay.app"

        // shortcut: guessed, as no real NayaPay payment screen has been read yet. A history list that says
        // "Successful" on its rows is queued too, and so is an old receipt opened from the history, with today's
        // time: both wait in review, where saving the old receipt would count that payment twice. Tighten it once a
        // real screen is seen. sync_test.dart runs PAID and RUPEES, so keep each one raw string.
        private val PAID = Regex("""\b(?:success|successful|successfully|completed)\b""", RegexOption.IGNORE_CASE)
        private val RUPEES = Regex("""\b(?:rs\.?|pkr)\s*,?\s*(\d[\d,]*(?:\.\d{1,2})?)""", RegexOption.IGNORE_CASE)
    }
}
