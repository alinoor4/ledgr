# LEDGR Build Plan v2

> A privacy-first Android expense tracker that builds your ledger from wallet SMS, app notifications and email receipts. Local-only: no account, no cloud, and no internet permission in the core app.

**Team:** FA24-BCS-013 and FA24-BCS-023 · CSC303, COMSATS Wah
**Stack:** Flutter (Android only), a little Kotlin, drift + SQLCipher. **Cost:** $0.
**Toolchain (checked Nov 25, 2026):** Flutter 3.47.3 stable, Dart 3.13.3, Android build-tools 37, and SDK platform 37 (`permission_handler` needs it; the platform is named `android-37.0`, so `android/app/build.gradle.kts` says `compileSdkVersion("android-37.0")`, and Gradle downloads it on the first build). Use the same Flutter version on both laptops.
**Replaces** [LEDGR_RECOMMENDED_IMPLEMENTATION_PLAN.md](LEDGR_RECOMMENDED_IMPLEMENTATION_PLAN.md) (v1, kept next to this file for reference). Same product with about half the moving parts, built so there is a working demo at the end of every milestone.

---

## 1. Scope and order

The full proposal, one channel at a time. After **M3** (about day 16) you have a complete, demo-ready project. M4 and M5 add the remaining channels; M6 (changed Dec 8) rebuilds the rest of MyMoney's features.

| Provider | Read from | Milestone |
|---|---|---|
| JazzCash, Easypaisa, your bank | SMS inbox | M2 |
| SadaPay, NayaPay | App notifications (they mostly don't send transaction SMS; **VERIFY**) | M4 |
| Emailed receipts | Paste box first, then share sheet (IMAP skipped, Dec 6) | M2, M5 |
| ~~Wallet app screens~~ | Dropped Dec 8, the user: "screen access disables bank accounts" (bank apps stop working while any accessibility service is on) | (M6) |

**Transactions come from texts and notifications only (decided Dec 8), plus the paste box, the share sheet and manual entry.** Since Dec 6 a bank can be read from both its texts and its app's notifications, so one payment can arrive twice; `importMessages` keeps it once (M4).

---

## 2. What changed from v1, and why

| v1 | v2 | Why |
|---|---|---|
| Kotlin SMS receiver → encrypted native queue → WorkManager drain → boot receiver | Read the SMS inbox for wallet senders when the app opens or resumes, and on pull-to-refresh | The inbox already stores every message durably, so nothing is lost when the app is killed, the phone reboots or a battery manager steps in. Multipart SMS arrive joined. Importing past months is the same query. Only limit: an SMS deleted before LEDGR next opens is missed. |
| Background sync for every channel | Sync when the app opens, for every channel | The ledger is only seen with the app open, so the user can't tell the difference. Removes WorkManager, foreground services and the per-brand battery-settings screen. |
| sha256 fingerprints with ±5-minute buckets | One channel per provider, plus a unique `(source, sourceRef)` index | No duplicates, and two real Rs 100 canteen payments a minute apart are never merged by mistake. |
| Parser templates as JSON assets | A Dart list in `parser.dart` | Still data, not logic. Tests run in plain Dart without loading assets. |
| Riverpod + go_router | `StreamBuilder` on drift `.watch()` streams; `Navigator` + `NavigationBar` | The course doesn't require them; two fewer libraries to learn and explain in the viva. |
| Two build flavors to prove "no internet" | No `INTERNET` permission at all until IMAP (M5b) | Flutter only adds `INTERNET` to debug and profile builds. Check the release APK (Section 6). |
| Computed balance + reconciliation screen | Show the balance quoted in the wallet's latest message, with "as of" | It's the provider's own figure, so it can't drift. Wallets whose messages never quote a balance (and Cash) use opening balance + transactions. |
| Regex category rules with priorities | Merchant → category map learned from your corrections, plus seeded keywords | Nobody writes regex on a phone. |
| Custom PIN pad and lock edge cases | `local_auth` with the phone's own PIN/pattern fallback | Android handles lockouts and changed fingerprints. |
| `FLAG_SECURE` always on | Release builds only | It blacks out screenshots, screen recordings and screen mirroring: your report screenshots and a projected demo. |
| Budget rows per month + local notifications | One monthly limit per category, warning shown in the app | No notification permission or background work needed. |
| Timestamps parsed from message text | The time the SMS arrived | Usually within seconds; parsing five providers' date formats is a rabbit hole. |
| `Money.tryParse` (v1 Appendix G) | `parseMinor` (Appendix B) | v1 returns `null` for `"Rs.500"` and `"Rs. 1,250.50"`: the dot in "Rs." survives the cleanup, so the whole-number part comes out empty. Confirmed by running both. |

**Dropped:** root detection (easy to bypass; v1 already made it warning-only), R8 obfuscation and split debug info (`flutter build apk --release` already shrinks the app), CI, widget/integration/migration tests, the 50,000-row performance test (one person makes about 100 transactions a month), a light theme (the design is dark; back in M6, Dec 8), separate wireframe/MoSCoW/taxonomy documents (the Assignment-2 dashboard and the corpus cover them), and the `crypto`, `csv`, `mocktail`, `workmanager`, `flutter_foreground_task`, `flutter_riverpod` and `go_router` packages.

**Later, only if you decide you need them:** PDF report export, budget alerts while the app is closed (a periodic job calling the same `sync()`), live updates without pull-to-refresh, IMAP IDLE, receipt OCR, Urdu UI. (Backup/restore moved into M6, Dec 8.)

---

## 3. Architecture

```
SMS inbox ───────────── readSms(afterMs, senders) ──┐
Notification listener ── queue file ── drain ───────┤
Share sheet / paste / IMAP fetch ───────────────────┤
                                                    ▼
      sync()   Dart · runs on pull-to-refresh (any tab) and from the Sync screen in the side drawer
      parse → categorise → write, in one drift transaction per batch
        ├─ payment                         → transactions (+ wallet balance from the message)
        ├─ OTP or promo                    → dropped, never stored
        └─ no template matched, has "Rs"   → review_items
                                                    ▼
      drift + SQLCipher ───── .watch() ─────► StreamBuilder screens
```

### Files

```
android/app/src/main/kotlin/.../MainActivity.kt    readSms channel, FLAG_SECURE (Appendix A)
android/app/src/main/kotlin/.../NotifListener.kt   M4
lib/main.dart           app, lock gate, bottom navigation, side drawer
lib/db.dart             drift tables, encrypted open, seed data
lib/money.dart          parseMinor, formatMinor (Appendix B)
lib/parser.dart         providers, templates, parse() (Appendix C)
lib/categorise.dart     merchant map, then keywords
lib/sync.dart           read each channel → parse → write
lib/screens/            records, edit, analysis, budgets, wallets, categories, sync (holds the review queue), lock, preferences  (M3 gets there from dashboard, transactions and analytics)
lib/theme/              app_colors.dart, app_theme.dart (from Assignment 2)
test/corpus.dart        anonymised messages with expected results
test/parser_test.dart   checks every corpus case, prints parse rate per provider
```

### Data (drift)

| Table | Columns | Notes |
|---|---|---|
| `wallets` | id, name, provider?, openingBalanceMinor, lastBalanceMinor?, lastBalanceAt? | One per provider, created on its first message; Cash seeded |
| `categories` | id, name, icon, excludeFromTotals | Food, Transport, Bills, Shopping, Mobile, Transfers (excluded), Income, Other |
| `transactions` | id, walletId, direction (debit/credit), amountMinor, counterparty?, categoryId, occurredAt, source (sms/notif/email/manual; the `screen` rows of Dec 7 stay), sourceRef?, rawText?, note? | Unique `(source, sourceRef)`. Every row has a category (Other when unsure), so the totals and Analysis queries agree |
| `review_items` | id, source, sourceRef, sender, body, receivedAt | Unique `(source, sourceRef)`; removed when added or ignored |
| `senders` | address (key), walletId? | The user's answer to the first-time prompt (M2). A null `walletId` means Ignore: never ask about that sender again |
| `merchant_categories` | merchant (key, lowercase), categoryId | Written by "Always use this category" |
| `budgets` | categoryId (key), monthlyLimitMinor | Same limit every month |
| `settings` | key, value | e.g. `smsCursor` |

- Money is `int` paisa. `double` only when formatting for display.
- Store times in UTC; show local time.
- The SMS cursor is the SMS `date`, not `_id`, and an SMS's `sourceRef` is `"<_id>:<date>"`: Android doesn't promise an `_id` is never reused after deletes.
- `schemaVersion` stayed 1 until Dec 8 ("change the schema and reinstall"). That is over: the first phone holds a real ledger, a reinstall deletes it with its Keystore key, and notifications, unlike texts, can't be imported again. From M6 on every schema change is a migration. **Built Dec 9 (`bae23bb`), installed 21:54:** `schemaVersion` is 2 (`wallets.icon`), with an explicit `onUpgrade` (drift's default throws when the version goes up) and a test in `test/db_test.dart` that creates a version-1 file from its exact old DDL, puts rows in it and opens it with the new code. M6b's category type and per-month budgets (if wanted) become version 3 with their own step. Installing the v2 build upgrades the real ledger in place at its first open, so back it up first: copy every `ledgr.sqlite*` file in `app_flutter/` into a new folder inside LEDGR's sandbox with `run-as` (so the copy is under the same Keystore key), while no sync is running. On Dec 9 the folder held only `ledgr.sqlite` (77,824 bytes), with no `-wal` or `-journal` beside it. `run-as` only works on a debug build, so install a debug build, as every time before: the release APK carries the same debug signature (`apksigner` digest `87c2230d…` for both), but it would lock `run-as` out of the ledger.

---

## 4. Verify on day 1

These decide whether the plan works on your phones. Check them before building anything else.

- [ ] `READ_SMS` can be granted on **both** phones when installed with `flutter run` or `adb install`. An APK sent over WhatsApp or opened from a file manager may be blocked by Android's "restricted settings" or Play Protect, so always install over USB. Dec 5: granted on the first phone (Android 11, `adb install`); the second is still to do.
- [ ] The exact sender `address` each provider's SMS has in the inbox (a shortcode or a name). Copy it from the spike's output; the shortcodes in v1 were never confirmed. Dec 5, first phone: JazzCash sends as `JazzCash`; Mashreq NEO sends as `8025` (exported) and Meezan Bank as `8079` (exported Dec 6: 76 messages, Mar–Sep 2026). `7220`, a bank by its wording (7 messages, Aug–Sep 2025), was saved with it and is on the ignore list (`ignoredSenders`, Dec 6): never read, never prompted about. `Jazz` and `JAZZ OFFER` (exact case, one space) are network promos and SIM-balance notices: LEDGR treats them as known senders and never reads them. All 23 messages from `JazzCash` so far are promos too (two layouts, both `ignore` templates): no JazzCash payment message has turned up on this phone, so there is no JazzCash payment template. Not recorded yet: Easypaisa, SadaPay/NayaPay, and the second phone. The team's spreadsheet of bank sender IDs (`private/Pakistan_Banks_Only_Inbound_SMS_Senders.xlsx`, 37 entries, git-ignored, not checked against any inbox) lists Easypaisa as `3737`, JazzCash as `8558`, Mashreq NEO as `Mashreq` and Meezan as `MBL`; but this phone's messages come from `JazzCash`, `8025` and `8079`, so the sheet matches none of the three. It gives hints only: a sender goes into the allow-list after it has been seen in an inbox, or after the user approves it at the first-time prompt (M2).
- [ ] What SadaPay and NayaPay actually send you (SMS, notifications, email), and their package names: `adb shell pm list packages | findstr /i "sada naya"`. Dec 5, first phone: NayaPay is `com.nayapay.app`; SadaPay isn't installed there (check the second phone). What each one sends is still unchecked (Dec 6: the notification listener's allow-list holds `com.nayapay.app`, JazzCash's app `com.techlogix.mobilinkcustomer` and, from the phone's package list, the banks' apps Meezan `com.ofss.tx.meezan` and Mashreq NEO `com.mashreq.pakistan`; the first real notifications will show what each sends. Also on that phone and on no list: JS Bank `com.JSBL.bank` and, probably, Easypaisa `pk.com.telenor.phoenix`, because the user hasn't asked for them.)
- [x] drift + SQLCipher: follow drift's current encryption docs rather than v1's Appendix F. The `sqlite3` package's native setup changed in 2025 (build hooks). Checked Dec 5 against `drift` 2.35.4 and `drift_flutter` 0.3.1. Under this Flutter SDK pub resolves `sqlite3` to 3.5.2, not the newer 3.9.2 first read; the setting is the same in both, and 3.5.2 lists SQLCipher libraries for all four Android ABIs and for Windows (so the laptop tests run on it too): add `hooks: user_defines: sqlite3: source: sqlcipher` to `pubspec.yaml`, and the build downloads a prebuilt, sha256-checked SQLCipher library from GitHub releases (Android: armv7a, aarch64, x86, x64). Per the docs that needs no NDK or cmake, but the first build needs internet. Set the key in `driftDatabase(native: DriftNativeOptions(setup: (db) => db.execute("PRAGMA key = '…'")))`. If the library isn't SQLCipher, `PRAGMA key` is silently ignored, so also assert that `PRAGMA cipher_version` returns a row. Don't add `sqlcipher_flutter_libs` or `sqlite3_flutter_libs`: both are empty stubs now. SQLCipher has its own licence and links OpenSSL on Android: credit both in the report. Proved on the Infinix (Dec 5, M1): the DB file's first 16 bytes are `0d68ce7f3ca4a3179a62773bae3d1434`, not `SQLite format 3\0`, and none of the table or seed names appear in the file. The key is stored in the Keystore-backed secure storage. The app refuses to open an unencrypted ledger, and it refuses to create a new key if `ledgr.sqlite` already exists without one.
- [x] `local_auth` needs `MainActivity` to extend `FlutterFragmentActivity` (done in M0, from Appendix A). On Android 8 and below it also needs an AppCompat parent for `LaunchTheme` and `NormalTheme` (done in M1, both `styles.xml` files). Not tried on a phone that old.
- [x] `android:allowBackup="false"` (M1): a restored backup brings back the encrypted DB without its Keystore key, and `flutter_secure_storage` then fails with "Failed to unwrap key".

---

## 5. Milestones

Every milestone ends with an app you could demo. With Claude Code writing most of the code, the slow parts are human: collecting real messages, testing on two phones, and understanding the code well enough to explain it in the viva. Give Claude Code one milestone at a time, and have whoever didn't build a feature review it.

**Member A (FA24-BCS-023):** Kotlin, database, security, device testing. **Member B (FA24-BCS-013):** corpus, parser, screens, analytics, IMAP. Swap if you like.

| Days | ≈ Finish | Milestone | Done when |
|---|---|---|---|
| 1–2 | Nov 27 | **M0** Spike + corpus | The app lists your real wallet SMS on both phones; anonymised corpus committed |
| 3–6 | Dec 1 | **M1** Manual ledger | You can log a day of spending by hand; data survives a restart; the DB file is encrypted |
| 7–12 | Dec 7 | **M2** SMS channel, done properly | Corpus ≥ 95% parsed with 0 OTPs/promos turned into transactions; a real payment appears after pull-to-refresh |
| 13–16 | Dec 11 | **M3** Tabs, analysis, budgets, export, hardening | **Complete project.** The five tabs work with real data, including everything the Assignment-2 dashboard showed (now spread over Records and Wallets), from a release APK |
| 17–20 | Dec 15 | **M4** SadaPay/NayaPay notifications | A SadaPay or NayaPay payment appears after sync |
| 21–24 | Dec 19 | **M5** Email | An emailed receipt becomes a transaction |
| 25–28 | Dec 23 | **M6a** Screen reading out; MyMoney's core (Dec 8) | No accessibility service in the APK; Add has TRANSFER and the keypad; Analysis has MyMoney's five charts; wallets can be added and edited |
| 29+ | the deadline (never given) | **M6b** The rest of MyMoney + report | Everything on the M6 list works with real data in LEDGR's look; report written |

Dates assume you start Nov 26. If your deadline comes first, stop after M3: it is a complete project on its own. M6 grew on Dec 8 to MyMoney's full feature set, which doesn't fit four days: M6a first, then M6b as far as the deadline allows.

### M0: Spike + corpus (days 1–2)
- Done Nov 25: Flutter project created (`flutter create --platforms=android --org pk.edu.comsats --empty`) and pushed to [github.com/alinoor4/ledgr](https://github.com/alinoor4/ledgr). The repo is **public**, so only anonymised messages may ever be committed. Keep raw exports in `private/`, which git ignores.
- Done: the Assignment-2 theme is in `lib/theme/`. The dashboard's source code is lost (the PDF has a placeholder where it should be), but the PDF kept its screenshots, saved in `docs/ui-reference/assignment2-dashboard/`. M1 builds the dashboard once, on live data, from those, instead of re-creating a static copy now that M1 would throw away. `docs/ui-reference/README.md` also covers the MyMoney apps the other screens start from: a base, not an exact copy, with our own icons and wording.
- **A:** done: `readSms` (Appendix A), `READ_SMS` in the manifest, and the throwaway spike screen `lib/screens/sms_spike.dart`. The debug APK builds (Dec 5: `aapt2` shows `READ_SMS`, plus `INTERNET`, which Flutter adds to debug builds only), and on Dec 5 it ran on the first phone (SMS granted, four senders exported). The second phone is still to do (steps below).
- **B:** write `test/corpus.dart` (the case format is in the file): 20+ real messages per SMS provider, anonymised (names, phone and account numbers, transaction IDs replaced; wording and layout untouched). Cover what you actually receive: sent, received, bill, top-up, ATM, failed, reversal, fee, plus OTPs and promos that must be ignored.
- **Both:** turn on Notification history (Settings → Notifications, Android 11+) and screenshot SadaPay/NayaPay notifications as they arrive. M4 needs about 20.

Running the spike, on each phone:
1. Connect the phone over USB (USB debugging on) and run `flutter run`, unlock LEDGR, and open the side drawer → **Sync** → **SMS spike** (debug builds only; M1 put it on the Sync screen, and `m3-tabs` deletes it, so use a debug build of commit `b18e5d9`). Allow SMS when asked: that is the first check in Section 4.
2. The spike lists every sender address in the inbox with its message count. Write each wallet's exact address into Section 4.
3. Tap a wallet's address to see its messages, newest first. Check that a long message shows in full (multipart SMS arrive joined).
4. On each wallet's screen, tap the save icon. Then, from the repo folder, copy the files to the laptop and delete them from the phone (`adb pull` needs `private/` to exist already):
   `mkdir private`
   `adb pull /sdcard/Android/data/pk.edu.comsats.ledgr/files private/<your-name>`
   `adb shell rm -r /sdcard/Android/data/pk.edu.comsats.ledgr/files`
5. Copy messages from `private/` into `test/corpus.dart`, anonymising each one as you go.

### M1: Manual ledger (days 3–6)
- drift schema (Section 3), opened with SQLCipher; random 256-bit key in `flutter_secure_storage`. Check that the DB file's first 16 bytes are not `SQLite format 3\0`. If SQLCipher takes more than a day, ship plain SQLite for now (Android already encrypts app storage on disk), fix the dashboard copy, and return to it after M3.
- Lock gate: `local_auth` on launch, and on resume after 60 s in the background. **Optional, and off until the user turns it on (decided Dec 6, built on `m4-notifications`):** a "Lock LEDGR" switch on a Preferences screen (first item in the side drawer) writes `lockOn` to the `settings` table, so there is no schema change. The gate waits for that setting before it shows anything; off, it never asks the phone; on, it locks at launch and after 60 s away, and the app bar's "Lock now" button appears. Switching it on from Preferences does not lock at once, and a setting that can't be read counts as on. With no screen lock on the phone, the lock still lets the user in (a snackbar says so). The cost of off-by-default, for the report: anyone who has the unlocked phone and taps LEDGR sees the ledger.
- The five tabs from Assignment 2 (Dashboard, Analytics, Budgets, Wallets, Sync) on live data through `StreamBuilder`, with an empty state on every list. (Dec 5, decided for M2: Sync leaves the bottom bar for a side drawer, and pulling down on any tab runs the sync, so the bar keeps four tabs. Dec 6, decided for M3: the tabs follow MyMoney instead, Records · Analysis · Budgets · Wallets · Categories.) The look of every screen is in `docs/ui-reference/` (the README maps each one to its plan screen); the Dashboard's source code is lost.
- Add, edit and delete a transaction (amount, wallet, direction, category, date, note). Seed the categories and a Cash wallet.

### M2: SMS channel, done properly (days 7–12)
- **Status Dec 6 (branch `m2-sms`):** done: the parser, categoriser, `sync()` with its cursor, the first-run history question, the first-time sender prompt, the review queue, the paste box, the side drawer, pulling down to sync and the one-payment-two-SMS fix (below). On the real `8025` export (36 messages) the parser gives 12 credits, 9 debits, 12 ignored and 3 left in review (card spends in dollars, by design); on the real `8079` export (76 messages) it gives 19 credits, 55 debits and 2 ignored (card OTPs), none left in review. Left: payment templates for Easypaisa and JazzCash (each needs exported messages), the real fee sum (below), the real anonymised corpus (`test/corpus.dart` holds invented values in the real layouts, so its parse rate says nothing about real messages: `test/private_exports_test.dart` is the check on a machine that has `private/`), syncing on launch and resume (built Dec 9, see "Sync without a pull-down" below), and deleting the spike (its methods now answer in debug builds only).
- **Templates come from real messages, a few at a time (decided Dec 6).** The user connects the phone and saves a sender's messages with the spike (steps in M0); done so far: Mashreq NEO (`8025`, Dec 5) and Meezan (`8079`, Dec 6). The raw files stay in `private/`, and each new layout becomes one template plus one corpus case with invented names and numbers. The corpus is never finished: every layout the parser misses lands in the review queue, so it keeps growing through testing and after launch (M3's Share layout). Easypaisa, SadaPay/NayaPay and JazzCash payments follow the same way once their messages turn up.
- **One payment, two SMS (found Dec 6, fixed Dec 6).** Meezan sent the same payment alert twice (same `TID`, identical text, 4 minutes apart: 1 pair in 76), and `sourceRef = "<_id>:<date>"` stored both. Now a provider can carry a `ref` pattern, like its `balance` one (Meezan: the date through the `TID`, since a TID repeats from day to day), and a message it matches is stored with `sourceRef = "<provider>:<direction>:<ref>"`, so the unique `(source, sourceRef)` index drops the second copy. The direction is in the key because a reversal shares the TID of the payment it undoes (seen: 72 s apart) and must stay its own row. No time-window matching: two real payments a minute apart must stay two rows (Section 2). Checked on the real `8079` export with `test/private_exports_test.dart`: every message with a TID gets a `ref`, and exactly one pair shares a key, the known duplicate. Limits: a message without a TID (card purchases, received, some debit alerts) has no `ref`, so a repeat of one is still stored twice; rows imported before the fix keep their SMS-id keys; Mashreq's `Trx Ref` can get a pattern the same way if its messages ever repeat.
- **Waiting for real data (decided Dec 6).** (1) Fees: every fee seen so far is Rs 0 (Meezan 5, Mashreq 6), so "a debit is the principal plus the fee" has only been tried on invented corpus values. When a message with a non-zero fee turns up, compare it with the account's real balance change before trusting the sum, then fix the sum and the corpus. (2) Message types not seen yet (Meezan balance alerts, ATM withdrawals, bill payments and the like) land in the review queue until they are exported and given templates.
- **Sync without a pull-down (built Dec 9, `fe996dd`, installed 21:54).** `Home` runs the sync quietly (`runSync(quiet: true)`) once the first frame is drawn, each time LEDGR comes back to the foreground, and one second after the notification listener tells it that it queued something (see M4). A quiet run never asks for anything: with SMS access not yet allowed it does nothing, so the explanation and Android's dialog stay with the pull-down; it says something only when it found something ("1 to review"), and fails without a word (a pull-down shows why). Every run waits its turn, a quiet one too, and a pull-down reports its own result (before, it returned at once, with no word). A quiet run used to give way to a run in progress, which could lose a wake-up: a notification queued after that run read the queue would have waited for the next open or the next notification (a test holds a sync open, queues one and expects a second read). Waiting costs one more cheap sync each if several pile up behind an unanswered dialog. It does not wait for the unlock: it only writes to the encrypted ledger, and a dialog it opens (the history question, the first-time sender prompt) sits under the lock screen until the user unlocks, because the gate hides the whole Navigator. `readSms` and `newSenders` now run on a worker thread in `MainActivity.kt` and answer on the main thread, since a scan of a big inbox on every open would stall the screen; the notification queue file stays on the main thread because the listener appends to it without a lock. Tests: `test/autosync_test.dart` (opening, nothing new, no SMS access, coming back, a burst of queued notifications, one queued while a sync runs). Not checked: how long a sync takes on the Infinix, or that the worker thread is faster there than the main thread was.
- `parser.dart` (Appendix C): for each provider, its senders, an optional balance pattern, and templates of kind `debit`, `credit` or `ignore`. A debit is the principal plus any fee. A foreign-currency amount (USD…) is never read as rupees: it stays unmatched and goes to review. Card OTPs and declined payments are `ignore`; a reversal is a credit.
- `parser_test.dart` runs the whole corpus, prints the parse rate per provider, and fails below 95% or when any ignored message becomes a transaction. These numbers go in the report.
- `sync()` for SMS: request `READ_SMS` with `permission_handler` → read since the cursor → parse → insert transactions or review items → update the wallet's last balance → move the cursor. All of it in one drift transaction, so a crash can't leave a half-finished import.
- First run asks "Import the last 6 months?" (the same query with an older cursor), so analytics has history on day one.
- Review queue on the Sync screen: unmatched messages that mention an amount. Tap one to open the add form prefilled with the amount found, or Ignore it. "Retry all" re-parses the queue after you fix a template.
- "Paste a message" box: runs every provider's templates on the pasted text and opens a prefilled add form. It lets you test the parser on the phone, and handles emailed receipts until M5.
- Categoriser: merchant map first, then seeded keywords (foodpanda → Food, careem/indrive/bykea → Transport, k-electric/sngpl/ptcl → Bills, daraz → Shopping), else Other. Changing a category offers "Always for <merchant>".
- First-time sender prompt: the first time a sender LEDGR doesn't know sends a message about a transfer, ask `"<sender> sent a message about a transfer. Track it?"`. **Track** asks which wallet it belongs to and imports that sender's last 6 months (so the message that triggered the prompt isn't lost); **Ignore** imports nothing. The answer is saved in `senders`, and that sender is never asked about again. Senders found together share one prompt, which can't be dismissed unanswered. A friend's number that texts about money prompts too; Ignore sticks.
- Finding those senders is a second Kotlin method, `newSenders(known)`, which replaces the spike's `smsSenders`. Over the last 6 months it asks Android for senders not in `known` (the providers' senders plus everything in `senders`) whose text mentions an amount and a transfer word (`Rs` or `PKR`, plus transferred, received, sent, debited or credited). The `WHERE` clause does the matching inside Android's own query and only `address` is returned, so the text never reaches the app; the prompt can show the sender ID only. Verified Dec 5 on the Infinix (Android 11, counted with `content query`, no text read): the provider accepts both `LIKE` and `GLOB` in the selection. LEDGR matches amounts with `GLOB '*Rs[ .0-9]*'` (case-sensitive) because `LIKE '%Rs%'` also matches words ending in "rs". On that phone the filter finds 3 unknown senders, so the first sync shows the prompt once.
- Permission screen, one plain paragraph: LEDGR reads the text only of SMS from senders you've approved, and the filter runs inside Android's own query. For any other sender it learns only the ID, and only when a message mentions a transfer, so it can ask you first.
- **The M0 spike is deleted (Dec 6, on `m3-tabs`):** `lib/screens/sms_spike.dart` and the `smsSenders` and `dumpSms` methods in `MainActivity.kt`. They read every sender address, which breaks the claim above. To run the spike on the second phone, build a debug APK of commit `b18e5d9` (for example in `git worktree add ../ledgr-spike b18e5d9`), which still has it.

### M3: Tabs, analysis, budgets, export, hardening (days 13–16)
- **Status Dec 6 (branch `m3-tabs`): all of M3 is built.** Step 1 (Records) is committed as `b18e5d9` and the rest as `66b23dc`. The five tabs work: Records, Analysis (month bar, bars by category, the last 6 months), Budgets (month bar, TOTAL BUDGET and SPENT, a card per limit that turns amber at 80% and coral at 100%, set-limit dialog), Wallets (the balance a message quoted, with "as of"; Cash adds up its own entries) and Categories (add, edit and delete your own, learned merchants). The drawer has Sync, Export CSV and About; review items have a Share layout icon; `data_extraction_rules.xml` is in; the spike is deleted (see below). `dashboard.dart` is gone (its last version is in the M2 commits). Checked on the laptop: the analyzer is clean, 41 tests pass (including widget tests that draw the three new screens and their dialogs from an in-memory ledger), and the release APK builds with `READ_SMS`, `USE_BIOMETRIC` and `USE_FINGERPRINT` but no `INTERNET`, not debuggable, `allowBackup="false"` plus the extraction rules, and no `smsSenders` or `dumpSms` in the dex or the Dart binaries. **Not done:** nobody has looked at the new screens on a phone (a debug build of M3 and M5a went onto the first phone on Dec 6, but its screen was asleep), and the release APK is not installed on either phone, so the Section 6 phone checks are still to run. No provider has a balance pattern yet (none of the messages seen so far quotes one), so every wallet except Cash shows "No balance in its messages yet" and the `[ All Wallets … ]` total is Cash alone until one does. Before this change those wallets showed their imported history added up, which is not their real balance.
- **Tab bar (decided Dec 6):** Records · Analysis · Budgets · Wallets · Categories: MyMoney's order and names, with Accounts called Wallets. It replaces Dashboard · Analytics · Budgets · Wallets, and Sync stays in the side drawer. Nothing in M2 depends on it, so none of it is built before M3. Layouts are in `docs/ui-reference/README.md`. Order, about a day each, because the later ones reuse the first:
  1. **Records** (day 13; a re-shape of what exists, not new): `dashboard.dart` and `transactions.dart` become `records.dart` (a wallet's own list stays in it, all months at once): a `MonthBar` (‹ December, 2026 ›) that Budgets and Analysis reuse, the strip EXPENSE · INCOME · TOTAL, the transactions grouped by day, and the + button. `watchTx` takes the month's range (`watchTotals` already does). The Dashboard's wallet cards and `[ All Wallets … ]` banner move to Wallets, and its "Automatic. Private." card becomes Records' empty state. It is also where you check what a sync imported.
  2. **Categories** (day 14; the only new screen): one list under the `[ All Wallets … ]` banner, each row a disc, the name, this month's total and a `…` menu, plus a + button. Add and rename, with an icon picked from `categoryStyles`, extended by about a dozen Material icons (rent, health, education, travel…). The eight seeded categories can be neither renamed nor deleted (the categoriser and the add form find Other, Income and the rest by name, and the totals rely on Transfers); your own can be both, and deleting one moves its transactions and learned merchants to Other and drops its budget (Other may have one already). Below the list, "Learned merchants" (Careem → Transport, a delete icon each): the only way to undo "Always use this category". One list, not MyMoney's Income and Expense split, because LEDGR keeps the direction on the transaction: no schema change.
  3. **Budgets, Analysis and Wallets** (days 14–15): the next three bullets. All three screens exist already; M3 adds the set-limit dialog and progress bars, the month picker and the 6-month view, and "as of" with tap-through.
- Analysis: month picker; spend by category as horizontal bars; spend vs income for the last 6 months. Transfers are excluded from totals. Built-in widgets are enough (`LinearProgressIndicator`, sized `Container`s); add `fl_chart` only if you want the Assignment-2 chart look. (Dec 6: built with bars only, no `fl_chart`, so no new package; the last 6 months are a row per month, newest first, with an expense bar and an income bar against the biggest figure of the six.)
- Budgets: monthly limit per category, a progress bar, and a warning colour at 80% and 100%.
- Wallets: quoted balance with "as of"; tap for that wallet's transactions.
- CSV export through `share_plus`, with a note that the file is not encrypted. Quote fields by hand (one line) instead of adding the `csv` package.
- Share layout (day 16), an icon on each review item that uses the same `share_plus`: opens the share sheet with the message's digits replaced by N, so a layout the parser missed can reach us by hand. Names stay in it, so show the text before it is sent. This is how templates keep arriving after launch with no `INTERNET` permission: nothing leaves the phone unless the user sends it.
- Hardening: `allowBackup="false"` plus data extraction rules; `FLAG_SECURE` in release builds only; never log message bodies; an About screen saying what LEDGR reads, with `showLicensePage`.
- The "Automatic. Private." card is gone (Records' empty state now says "Pull down to read new bank messages"). Put its privacy sentence on the About screen, worded for what ships, not for email and screen reading.
- Build the release APK, install it on both phones and run the Section 6 checks now, not the night before the demo.

### M4: SadaPay/NayaPay notifications (days 17–20)
- **Status Dec 6 (branch `m4-notifications`, on top of M5a's `248e8f5`; committed as `140d62f`, installed as a debug build on the first phone):** the listener (`NotifListener.kt`, allow-list `com.nayapay.app` and JazzCash's `com.techlogix.mobilinkcustomer`: SadaPay's package id is still unknown, and JazzCash's comes from the phone's package list, so it is unconfirmed until one of its notifications arrives), its queue file `files/notif_queue.jsonl`, `readNotifs`/`ackNotifs` (the queue is trimmed only after the import has committed; a line that doesn't parse is skipped, not fatal), `Provider.channel` (a `'notif'` provider is never read as SMS), `source` on `Sms` and `Draft` (a notification keeps its own `(notif, ref)` key through review, Retry all and saving by hand), the drain at the end of `syncSms` (outside `_sync`, which returns early on almost every run) and a Notification access tile on the Sync screen; the About screen says what the listener is handed (every app's notifications) and what it keeps (NayaPay's and JazzCash's only). NayaPay has **no template**: every notification that mentions an amount waits in the review queue. Left: the templates (they need real notification texts), the SadaPay package (Dec 9: the app isn't on the first phone, so its id can't be read there; the second phone may have it), the re-post check below, the Android 13+ restricted-settings step (built Dec 9: the Sync screen says to open App info, tap the three dots and choose "Allow restricted settings" when the switch is greyed out; the rule is documented for apps installed from a file, but the first phone runs Android 11, so it has never been seen), and the rest on a phone. Dec 6 evening: the user turned access on and a real NayaPay notification was read into the review queue, so the listener, the queue file and the drain work end to end; with no template it waits there, and Retry all cannot change that. The user then said JazzCash's app sends payment notifications too, which is why JazzCash is on the list above.
- **All the banks' notifications, checked against their texts (asked for Dec 6; on `m4-notifications`).** The allow-list now holds four apps (NayaPay, JazzCash, Meezan, Mashreq NEO). Meezan and Mashreq notifications use their SMS providers' keys, so each bank is one wallet. None of the four has a notification template yet, so a notification that mentions an amount waits in review unless a text already reported it. **The rule (`importMessages`, so every channel and Retry all pass through it):** the text is the record and the notification counter-checks it, so a notification is dropped when its wallet already has a text for the same direction and amount within 10 minutes, whether that text is stored or waiting in review (counted as "cross-checked" in the line under the pull-down); and a text that arrives after its notification deletes that notification's review item, one at most, so two identical payments stay two. Direction and amount of an unparsed message come from `looksLikeCredit` and `findAmount`, and when either is uncertain the notification stays (a duplicate in review, never a lost payment). Known limits are in the `shortcut:` comment above `_samePayment` in `lib/sync.dart`: the 10 minutes is a guess, a debit with a fee is stored as principal plus fee, and one stored row stands for every later message of its amount in the window (since Dec 7 a text whose payment the user already saved from a notification is dropped, its quoted balance still counting; before that it was stored again). A notification that shows a one-time code written next to its word ("OTP is 482913", "482913 is your OTP") is dropped in `NotifListener.kt` before anything is written, since the queue file is plain text. The pattern is deliberately tight: a bank's payment alert often ends "never share your OTP", and a drop leaves nothing to review or retry (NayaPay has no text to fall back on), so a notification that only mentions OTP is kept; "OTP for Rs 500 is 482913" and other wordings get through to review. `sync_test.dart` runs the pattern against both kinds. The user's wish to put the screen **above** both was built in M6 (Dec 7) and dropped on Dec 8.
- **Getting the real layouts (my procedure, not the user's rule).** Review items live in the encrypted database, out of reach of the masking script, but the queue file is plain text until the next sync. So after access is on and a NayaPay notification has arrived, the user does not pull down; the file is copied, byte for byte and without printing it, from Git Bash: `adb exec-out run-as pk.edu.comsats.ledgr cat files/notif_queue.jsonl > private/<new dir>/notif_queue.jsonl` (PowerShell's `>` can re-encode non-ASCII text, and a mangled layout makes a wrong template). Check that the local byte count equals `adb shell run-as pk.edu.comsats.ledgr wc -c files/notif_queue.jsonl`. It is then read only through the masking script, as the SMS exports were. A pull-down moves the text into the database. Until then the text sits unencrypted in LEDGR's private storage, which the user should know. A file that never appears while the tile says "on" (check names and sizes only: `ls -l files/`) means the listener wasn't running when the notification came; see the next bullet.
- **The listener goes quiet whenever LEDGR is killed (an install, or the phone clearing it), and opening LEDGR now reconnects it (found Dec 6 21:20 on the Infinix).** An install (or any kill) takes LEDGR's process down, and the phone's "AutoStart Limit" then refuses to start it in the background just to bind the listener (logcat: `Unable to launch app pk.edu.comsats.ledgr ... AutoStart Limit`, `Unable to bind notification listener service`, three tries, then nothing). LEDGR stays in `enabled_notification_listeners`, so the Sync tile still says "on", but Android lists it among no live listeners and nothing is captured. The fix is in `MainActivity.onResume` (`reconnectListener`): when access is on and `NotifListener.connected` is false (set by `onListenerConnected`/`onListenerDisconnected`), it calls `requestRebind` and switches the listener component off and on with `DONT_KILL_APP`, the usual way to make Android try to bind a listener again. It rebinds only what the user already allowed. **Verified Dec 7 19:14 on the Infinix (build `38366cf`):** with LEDGR killed and the listener down, LEDGR was started in the background with the screen asleep; Android logged the package-changed broadcast 5 s later and the listener was live 19 s after the start, more than three minutes before Android's own next retry, same pid, no crash. So the component switch works; whether `requestRebind` contributes is unknown (I believe it only undoes a `requestUnbind`). The switch runs on every resume while the listener stays down. **Correction (Dec 7): it is not only installs.** The phone kills LEDGR in the background too (the queue was drained at 22:35 on Dec 6, so the listener was up after the install, and by 19:02 on Dec 7 it was down again with no install in between). Android retries the bind about every 5 minutes, and the AutoStart Limit refuses each try while LEDGR isn't running. So bank notifications are lost from the moment the phone kills LEDGR until it is next opened. Not checked: a real notification captured after a reconnect. Durable fix, the user's: allow auto-start for LEDGR in the phone's own app manager. Left: reading the notifications still in the shade (`getActiveNotifications()`) when the listener connects, so those posted while it was down are caught up. **Dec 8:** with screen reading gone this matters again (while it was on, Android restarted LEDGR within seconds of every kill), so auto-start and the catch-up move up into M6; the catch-up was built the same day (M6, "What the removal costs"). **Dec 9:** the listener now tells an open LEDGR when it queues something (`MainActivity.onQueued`, the channel call `queued`), so a notification caught up on after the reconnect, 20 to 45 s after LEDGR is opened on the Infinix, is imported within a second by itself and not at the next pull-down; the Sync screen now says to allow auto-start in the phone's own settings.
- `NotificationListenerService` with an allow-list of the package names from Section 4. Every other notification is dropped before it's read.
- The listener runs while LEDGR is closed, so it appends title + text to a small queue file in app storage, and `sync()` drains it. Plain text is acceptable: it stays in private app storage only until the next sync, and the same text was already in the notification shade.
- `sourceRef` = notification key + post time. Check on a real phone that wallet apps don't re-post the same notification.
- Templates and corpus cases for SadaPay/NayaPay, written from the notification screenshots.
- Sync screen: how to grant and revoke access, including the "Allow restricted settings" step Android 13+ may require for sideloaded apps (**VERIFY**).

### M5: Email (days 21–24)
- **Status Dec 6: 5a is done, 5b is skipped.** 5a is committed as `248e8f5` on `m5-email`, on top of M3's `66b23dc`. M5 was built before M4, which had been set aside in a stash and is restored on `m4-notifications` on top of it. `MainActivity` keeps a plain-text share until Dart asks for it (`takeShare`), and `Home` asks at start and on every resume, then opens the add form through `openFromText`, which is the paste box's reader made shared. `launchMode` is now `singleTask`, so a share into the running app arrives in `onNewIntent` and not in a second instance (which would open the database twice). A shared text is read as a receipt: the amount written after "total" or "amount paid" (`findTotal`), an expense unless it says credited or refund (most receipts say "received"), the email's subject as the note, and the text itself is not stored. Every one is saved as `manual`, because the user presses Save. The analyzer is clean, 45 tests pass, and the release APK's permissions are unchanged: READ_SMS, USE_BIOMETRIC and USE_FINGERPRINT, no `INTERNET`. A debug build of it went onto the first phone on Dec 6 with the screen asleep: an adb share reached the running app, but nobody has seen the form. **5b is skipped (the user's decision, Dec 6):** it would add `INTERNET` (the About screen and Section 6 say there is none), and it needs a mailbox app password and sample receipts, neither of which exists. Its description stays below in case it is ever picked up.
- **5a, no internet:** accept Android's share sheet (`text/plain`), so "Share → LEDGR" from Gmail opens the same prefilled add form.
- **5b, IMAP (skipped Dec 6, not planned):** `enough_mail`; app password in `flutter_secure_storage`; on `sync()`, fetch new mail from allow-listed sender addresses; save the last UID only after the DB write succeeds. Gmail needs 2-Step Verification and an app password (**VERIFY** current rules). This adds the `INTERNET` permission and ends the "provably offline" claim; if that claim matters for your grade, ship IMAP as a separate build flavor.

### M6: MyMoney, fully, from texts and notifications only (decided Dec 8; replaces screen reading) + report
- **The decision (Dec 8, the user):** "we need to re build my money fully and get the transaction details from notifications and messages only cause screen access disables bank accounts". With LEDGR's accessibility service on, the user's bank apps stopped working. They check Android's global accessibility switch, so LEDGR could not exempt them (Dec 7, below). Screen reading is dropped for good: every payment comes from a text or a notification, plus the paste box, the share sheet and manual entry. For the report this is the result the old M6 asked for: banking apps that block accessibility services, recorded. Until the removal build is installed, a blocked bank app is fixed by the user switching LEDGR off under Settings → Accessibility.
- **Step 1: take screen reading out** (M6a; built Dec 8). Deleted: `ScreenReader.kt`, its `<service>` in the manifest, `res/xml/screen_reader.xml` and `res/values/strings.xml` (it held only the service's description); the Sync screen's "Screen reading" tile and the `screenAccess`/`openScreenAccess` channel methods (`notifAccess` is back to its M4 form, and `WALLET_APPS` and `ONE_TIME_CODE` are private again); the receipt template `jc.screen.sent`, the JazzCash `ref` pattern, the `date` group with `_date` and `Parsed.at` (only the receipt had a date), and the rule that a screen needs its own date; their tests and corpus cases; the About and Sync texts about screens. Kept: `jc.sent`, `np.received`, `np.sent`, the text/notification cross-check, the transfer pairing and the learned name; the pairing tests now use Meezan's text and NayaPay's notification, the two named legs left. **Leftover screens:** the phone's queue and review list may still hold screens from Dec 7 on, and a template must never read one (JazzCash's notification inbox shows old payments in `jc.sent`'s words, so a parsed one is a payment that never happened). So the drain still passes each line's `source` on, and `importMessages` never parses a `screen` message, whether from the queue or from Retry all: it waits in review, or is dropped when a stored payment matches. `'screen'` stays first in `_rank`: the rows stored from screens on Dec 7 still hold their payments against a later text or notification, and a template-read message retires a leftover screen's review item. A receipt's paisa stood in a view of their own, so its first amount may not match the stored payment and it can stay in review; dismissing it loses nothing. **Install order:** the user switches LEDGR off under Settings → Accessibility first, since Android may no longer list a service that is gone; after the install, check read-only that LEDGR is absent from `enabled_accessibility_services` (count matches for `ledgr`, so no other app's service is printed).
- **What the removal costs:**
  - *The listener drops again.* While screen reading was on, Android restarted LEDGR's services within seconds of the install and of every background kill (Dec 7, 20:48 to 21:15: a kill about every 5½ minutes with the screen asleep, all in the events log). Without it, expect M4's behaviour back: a kill leaves notification access off until LEDGR is opened, and wallet notifications in between are lost. So (1) allowing auto-start for LEDGR in the phone's app manager becomes necessary (the user's to do); (2) the catch-up M4 left open moves up. **Built Dec 8 (`37a2435`), installed 21:04:** when Android connects the listener (`onListenerConnected`), it queues the wallet notifications still in the shade (`activeNotifications`) that were posted after the newest one it queued. That time is kept as `lastQueued` in the listener's own SharedPreferences, written with `commit`, so a kill right after a queue can't queue it twice. The first connect of this build only marks the time, because an older build may have queued what the shade holds. It can't bring back a notification the user swiped away or the app withdrew; (3) check both on the phone after the removal build: force-stop LEDGR, make a small payment, then open LEDGR and pull down.
  - *JazzCash transfers lose the name.* JazzCash's notification names only the IBAN; the name came from its receipt screen. So JazzCash → NayaPay no longer pairs, and no JazzCash transfer can teach LEDGR the user's name. Still working: NayaPay's notifications and Meezan's texts carry names, so a transfer between those two pairs and teaches it; the name can be taught by hand with the screens that exist (file one "received from <you>" payment under Transfers with "Always use this category": that is the same learned merchant); and the phone may have learned it already, if Retry all ran on `cbbf6e9` (ask the user). **Proposed rule change, needs the user's OK:** once the name is known, a nameless payment of the same amount on another wallet within 10 minutes of a payment to or from that name is the transfer's other leg and goes to Transfers too. It loosens the Dec 7 "same name" rule.
- **Step 2 on: MyMoney's features, most useful first.** Layouts are in `docs/ui-reference/README.md`. Each item says what it adds to the APK, because the release permission list is the report's privacy proof (Section 6).
  1. *Add/edit* (M6a; **built Dec 8, `a2993ba`, installed 21:04**): MyMoney's layout: `INCOME | EXPENSE | TRANSFER`, the Account and Category buttons with bottom-sheet pickers (From and To for a transfer), the note, the amount with backspace, the calculator keypad (`+ − × ÷ =`, worked out by `evalMinor` with × and ÷ first and rounded to the paisa; each number up to 9 digits and 2 decimals) and a date and a time row. A transfer is two rows in Transfers, the debit on From and the credit on To, linked without a new column: a row LEDGR adds has source `transfer` and is named after the other wallet, and one of them holds `peer:<the other's id>` as its ref, so editing or deleting one changes both (`saveTransfer`, `deleteTransfer` in `lib/sync.dart`). An existing row can be made a transfer: one read from a message keeps its source, ref, name and words, and its direction picks its side. The other side takes a message's row already there for it (same wallet, direction and amount within 10 minutes, in no linked pair), so JazzCash → NayaPay, which doesn't pair by name, is filed under Transfers without a third row; two messages' rows are filed together but not linked. A text or notification that arrives after a transfer typed in is dropped as that payment (`_outranked` counts `transfer` rows). Deleting a transfer removes the rows LEDGR added and files a message's row again as its import did, but never back into Transfers by a learned name. **One row (the user's request, Dec 8):** Records shows each transfer as one card, "From → To", "Transfers · when" and the amount unsigned (`pairTransfers`): a linked pair, or two messages' rows in Transfers that are a debit and a credit of one amount on two wallets within 10 minutes (the rule that filed them; closest in time first), which the form then opens, edits and deletes as one too. A wallet's own list still shows its leg alone, and the CSV keeps both rows (Transfer out, Transfer in). Not offered: TRANSFER on a review item (save it, then edit it) and INCOME or EXPENSE on a linked transfer (delete it to undo it). Adds nothing.
  2. *Analysis* (M6a; **built Dec 9: the charts `cf5c254`, installed 20:07; the tap details `bae23bb`, installed 21:54**): the five charts behind an outlined menu button, under the same EXPENSE · INCOME · TOTAL strip as Records (`MonthHeader`, now shared). Expense and income overview: a donut with its legend, then a row per category with a bar and a percentage. Expense and income flow: a line over the month's days (hollow dots, the 1st and every 7th day on the axis), then a Sunday-first month calendar with each day's total ("-12.8K"; each cell has a spoken label). Account analysis: a pair of bars per wallet, then a row per wallet with "This period:" and spent and received chips (the same `SpentReceived` chips the Wallets tab shows, labelled "This month:" there). A sixth entry, "Last 6 months", keeps M3's month-by-month bars. Every chart is worked out in Dart from the month's rows (`watchTx`), Transfers left out, so `watchSpend` is gone; a screen reader gets one line per chart, since the same figures are listed under it. Adds `fl_chart` 1.3.2 (pure Dart, no permission); this reverses Dec 6's "bars only". **Tap details (built Dec 9, installed 21:54):** tapping a donut slice grows it and puts its name and percentage in the centre (tap it again, or outside, to clear); touching the flow line shows that day and its total. **Not built:** the periods (a week, 3 and 6 months, a year), because every tab here is a month at a time and they would need a control on each; that decision stands until the user asks for them. Looked at as images (invented data, Flutter's Roboto font, 360 dp wide): the layouts match MyMoney's; not seen on the phone.
  3. *Wallets* (M6a; **built Dec 9, `bae23bb`, installed 21:54**): a pinned "all wallets" banner over a card per wallet: its icon, name, balance and "as of", a `…` menu (Edit; Delete where allowed), and under it the "This month:" spent and received chips, Transfers left out. An outlined ADD NEW WALLET button ends the list. The form has an Initial amount (`openingBalanceMinor`: in the balance, in no month's totals; shown when adding, and when editing a wallet whose balance LEDGR adds up itself), a Name (24 characters, unique ignoring case) and seven icons (a wallet saved without one keeps the plain wallet glyph in its provider's colour).
     - **Which wallets add up their own entries** (balance = initial amount + credits − debits): Cash and the ones made here (provider `manual`). A wallet from the sender prompt still says "No balance in its messages yet", and a message provider's wallet takes its balance from the messages.
     - **Which can be deleted:** the ones made here and the sender prompt's; not Cash, and not a message provider's, because the next message would create it again and its history can't be read a second time. Deleting asks first and says how many transactions go with it. In one transaction it deletes the wallet's rows, both legs of any transfer to or from it (a message row on the other wallet is filed back under its category, not deleted), forgets the sender tracked into it and deletes the wallet. A forgotten sender is asked about again, with "Track or Ignore", the next time it texts about a transfer; the first version made it an ignored sender, which is never asked and which nothing in the app could undo, so a deleted bank wallet silently stopped that bank's texts. Renaming a wallet renames it in the other leg of its transfers.
     - Adds `wallets.icon` (schema 2, Section 3) and no permission. Looked at as images (invented data, Flutter's Roboto font); not seen on the phone.
  4. *Categories* (M6b): MyMoney's Income and Expense sections and the Type switch in the add dialog: a type column on categories; the add form then offers the matching type's categories. Adds nothing.
  5. *Records* (M6b): search, filter (wallet, category, type), a record's detail view and the `…` menus. Screenshot MyMoney's versions first (README, "Still not shown anywhere"). Adds nothing.
  6. *Budgets* (M6b): the `…` menu per card (Change limit, Remove budget) is already built (M3). MyMoney's per-month limits only if wanted: today one limit holds for every month (Section 2), and per month needs another column.
  7. *Drawer and Preferences* (M6b): **Backup & Restore**: a file out through the share sheet and back through the system file picker; the database key lives in the Keystore and `allowBackup` is off, so the backup is encrypted with a passphrase the user types, and restoring replaces the ledger after a warning (a file-picker package may be new; no permission). **Delete & Reset**: deletes the ledger and its key after a confirmation. **Preferences**: Appearance (a light theme beside the dark one, which Section 2 had dropped; decimals shown or not), Security (the lock, built), Notification (a daily reminder: adds `POST_NOTIFICATIONS` on Android 13+ and a scheduled local notification, so a package and a permission).
  8. *First run* (M6b): MyMoney's wizard layout for LEDGR's own steps: SMS permission, "Import the last 6 months?", notification access and the auto-start advice. No currency or usage-statistics step.
  9. *Pro extras* (M6b, last): a home-screen widget with this month's spent and received (`home_widget` plus a native Android layout: native code to build and to explain in the viva); MyMoney's themes are the light theme above.
- **Kept out unless the user says otherwise:** usage-statistics and crash-report opt-in (LEDGR collects nothing and ships no analytics), Like, Help and Feedback (no store listing to send people to), currency choice (the parser reads rupees only, so a symbol setting would be cosmetic), MyMoney's passcode pad (the lock uses the phone's own PIN, pattern or fingerprint).
- **Look (the user's Dec 5 rule, kept):** MyMoney's features and layouts, in LEDGR's colours with Material icons; MyMoney's icons are its developer's artwork. Changed only if the user says so.
- **Schema:** the wallet icon is `schemaVersion` 2 (built Dec 9, Section 3). The category type and per-month budgets (M6b, if wanted) are version 3, with a test that upgrades a version-2 file; the TRANSFER link needed no column (a `peer:` ref, item 1). The column the `_samePayment` shortcut waits for ("marking a matched row") can come along with version 3.
- **Report:** the channel comparison is SMS vs notifications vs share/paste, with screen reading as tried and dropped: JazzCash's app allowed it, the bank apps stopped working while it was on, and it kept the listener alive after kills, an upside that goes with it.
- **Status Dec 9, evening (branch `m4-notifications`, tip `bae23bb`, nothing pushed):** M6a is built, committed (`fe996dd` sync on open and the `queued` push, `bae23bb` Wallets, schema 2 and the Analysis taps) and installed on the first phone at 21:54 (arm64 debug, 27 s, 1.1 GB free). Before it, the ledger (77,824 bytes) and the empty queue file were copied into `backup-before-v2/` inside LEDGR's sandbox, with an equal checksum; the first open of this build upgrades the ledger to schema 2 in place, and what that did is recorded below once it has been opened. 100 tests pass and the analyzer is clean; the first commit's tree was tested on its own too. M6b (items 4 to 9) has not started and waits for the user's word.
  - **Open and not mine to close:** templates for Easypaisa, a JazzCash payment text, a payment with a fee, and Meezan's and Mashreq's notifications (all need real messages); the real anonymised corpus; SadaPay's package id (the app isn't on the first phone, checked read-only); whether to add Easypaisa's app (`pk.com.telenor.phoenix`, probably) to the notification list, which the user hasn't asked for; auto-start for LEDGR in the phone's manager; the user's OK on the nameless-leg rule (M4); the user looking at the new screens.
  - **Open and waiting on the phone:** the catch-up on a real missed notification (force-stop LEDGR, make a small payment, leave its notification in the shade, open LEDGR: with the `queued` push it should appear by itself once the listener reconnects); a sync's duration on the Infinix; the worker thread.

#### Screen reading, Dec 6 to 8 (dropped Dec 8): what was built and found
- **First real screen read, Dec 7 19:47 (build `822cbf5`, the user switched screen reading on at 19:39):** LEDGR read JazzCash's success screen (12 views, "successful" and one rupee amount), so **JazzCash's app allows an accessibility service**, and JazzCash's notification arrived the same second, which **confirms its package `com.techlogix.mobilinkcustomer`**. A NayaPay notification followed 7 s later. Only lengths and filter matches were looked at (scratchpad `queue_meta.py`); the queue copy is in `private/ali-dec7-queue/`. None of the three has a template yet, so at sync the screen read waits in review, the JazzCash notification is dropped against it as the same payment, and the NayaPay one waits on its own wallet. Not checked yet: NayaPay's, Meezan's and Mashreq's screens.
- **Templates from that transfer, and transfers between the user's own wallets (Dec 7, the user's requests, then "commit it and install it").** Written against the three real lines through the whitelist mask (scratchpad `mask_queue.py`), with invented copies in `test/corpus.dart`: JazzCash's receipt screen `jc.screen.sent` (debit; the date leads, the paisa sit in a view of their own, so `parse()` drops spaces inside an amount), JazzCash's notification `jc.sent` (debit, names only the IBAN) and NayaPay's `np.received` (credit, "received from <name>."). **The receipt's own date** (24-hour, checked against the read time: 0 min apart) becomes the payment's time, so an old receipt opened from history meets the payment its notification stored back then and is dropped; a receipt opened twice has one `ref` (its date through the account), so the unique index stores it once; a date that can't be read sends the receipt to review rather than to today. When the notification is stored before the receipt, the receipt's name is copied into it. **The user's rule (Dec 7): when the sender's and the receiver's name are the same it is a transfer, not income or expense.** A message names only the other side, so `_selfTransfer` in `lib/sync.dart` looks for a payment out to a name from one wallet and a payment in from the same name (case ignored) to another, same amount, within 10 minutes, and moves both to Transfers, which every total leaves out (the CSV export's Type says Transfer out or Transfer in). Not paired: a transfer with a fee, one whose other wallet LEDGR doesn't read, two legs with differently written names (Meezan's texts may shorten a name, the corpus layout has `Z.ABBAS`, where NayaPay writes it in full); a friend paying back the same amount into another wallet within 10 minutes is taken for a transfer. The local check (`test/private_exports_test.dart`, metadata only) reads all three real lines, amounts equal to the first figure, and finds the one same-name pair. **Data collected Dec 7:** a fresh SMS export of 8025, 8079 and JazzCash into `private/ali-dec7/` (142 texts): Mashreq 42 (23 read, 16 ignored, the same 3 in review as Dec 5), Meezan 76 (74 read, 2 ignored, one twice-sent alert kept once by its ref), JazzCash 24 (all promos, still no payment text). 69 tests pass, the analyzer is clean.
- **After that install (Dec 7, 20:31-20:37), the user's test payments, and their choice to learn their name.** New layouts, read through the mask: NayaPay's money-out notification (`np.sent`, "Rs. N sent to <name>."), a JazzCash receipt that says "Transferred to Other Wallet" (a transfer to Easypaisa's bank; `jc.screen.sent` now takes any "transferred …" line), and JazzCash's in-app notification inbox, a list of past payments in the notifications' own words, which `jc.sent` matched, so the build of `fc98823` would have stored it as a new payment. **Fixed in `importMessages`: a screen is taken as read only when its template reads the payment's own date on it**; any other waits in review like an unread screen, or is dropped as a payment already stored (opening that inbox adds a review item unless its newest payment is stored and within 10 minutes). NayaPay also posted one status notice five times in under a second (no amount, so dropped; a payment notification posted like that would be stored several times, as same-source repeats are never cross-checked: not seen so far). Comparing names (true/false only): all four payments of the evening went to the user's own name, but the 20:31 and 20:37 ones have no receiving side LEDGR reads, so the pair rule left them as expenses. **The user chose (Dec 7): learn the name from a transfer.** When `_selfTransfer` finds a pair, the shared name is remembered like a learned merchant filed under Transfers (shown under Categories, forgettable there), every stored payment to or from it moves to Transfers, and later ones are filed there on import, Easypaisa and banks included. Risk: a friend paying back the same amount into another wallet within 10 minutes would be learned as the user. 71 tests pass, the analyzer is clean.
- **Dec 7, later: all four wallet apps (the user's request, "for standardization"; committed as `822cbf5`).** The reader now takes the same list as the listener (`NotifListener.WALLET_APPS`; `screen_reader.xml` repeats it for Android and `sync_test.dart` checks the two agree), and remembers the last payment per app and amount. **Objecting apps:** a bank app that hides its screens from accessibility simply isn't read, and its payments come from texts and notifications as before; one that refuses to run while any accessibility service is on checks Android's global switch, not LEDGR's app list, so LEDGR can't exempt it: the user turns screen reading off (the Sync tile and Android's description say so) and LEDGR goes by texts and notifications. **The rule changed with it**, because the three SMS banks' texts are read by templates and no screen is: a payment already in the ledger is not added again from any other source; a message a template reads goes into the ledger and retires the others waiting in review; and only between unread ones does the rank (screen, text, notification) decide. Without this, viewing a Meezan payment screen would have put a duplicate in review next to the text's transaction. 64 tests pass, the analyzer is clean, the debug APK builds.
- **Status Dec 7: built for NayaPay (the user's go-ahead and first app, Dec 7), committed as `d2fd549` on `m4-notifications`, never run on a phone.** `ScreenReader.kt` is an `AccessibilityService` that Android hands NayaPay's windows only (`res/xml/screen_reader.xml`, `packageNames="com.nayapay.app"`). On each window change (throttled to 500 ms) it gathers the text of every view, and keeps the screen only when it reads like a finished payment ("success", "successful", "completed" plus a rupee amount, a guess until a real screen is seen) and shows no one-time code. The same amount seen again within a minute of its last sighting is the same payment, so a screen whose text changes while it loads is queued once. A kept screen goes into the notification queue as a line marked `"source":"screen"`, so `readNotifs`/`ackNotifs` and the drain carry it unchanged, and it is imported as `source = screen`. The cross-check in `lib/sync.dart` is now one ranking, `_rank = ['screen', 'sms', 'notif']`: a message is dropped when a source above it already reports the payment, and one stored after a lower source's review item retires one per lower source. The Sync screen has a second tile, "Screen reading", which opens Android's Accessibility settings (only the user can switch it on), and the About screen says what is read. No new permission: the service is bound through `BIND_ACCESSIBILITY_SERVICE`, which only the system holds. 64 tests pass (including the screen filter, read out of `ScreenReader.kt`), the analyzer is clean, and the debug APK builds with the service and its config in it. Not checked: anything on the phone, which is unplugged: whether NayaPay blocks accessibility services, what its payment screen says (no template, so every screen read waits in review), whether the AutoStart Limit also stops Android rebinding this service after an install, and whether the other bank apps (JazzCash, Meezan, Mashreq) refuse to run or warn while any accessibility service is on, whatever `packageNames` says (if one complains, switch screen reading off). An old receipt opened from NayaPay's history is queued like a new payment, with today's time. Limits are in the `shortcut:` comments in `ScreenReader.kt` and above `_samePayment`.
- **The user's hierarchy (Dec 6; built Dec 7, see above):** the screen read first, then the text and the notification counter-checking it. "First" can only mean which source wins when they disagree, never when it runs: the screen is readable only while the user has that bank's app open, so a payment seen on the screen is the record and a text or notification for it is the check, and a payment with no screen read falls back to the text, then the notification. It needs (1) the user to accept that LEDGR reads other apps' screens (the About screen says today that it doesn't), (2) the user to switch the accessibility service on themselves, in Android's settings, (3) real "payment successful" screens to write templates from, and (4) a bank app that allows it: many block accessibility services or set `FLAG_SECURE`. Start with one app. The cross-check in `lib/sync.dart` is written per source, so a `screen` source slots in above `sms`.
- `AccessibilityService` limited by `packageNames` to one wallet app. Read the "payment successful" screen and send the text through the same pipeline (`source = screen`).
- Many banking apps block accessibility services or mark screens `FLAG_SECURE`. If yours does, record that; it's a valid result.
- Write the channel comparison for the report: effort, reliability and privacy of SMS vs notifications vs email vs screen.

---

## 6. Testing and checks

- `parser_test.dart` over the corpus: the test that matters, and the headline number in your report.
- Small unit tests: `parseMinor`, the categoriser, and `sync()` importing the same SMS twice → one row (in-memory drift).
- Emulator: `adb emu sms send 8558 "<message>"` injects a test SMS (**VERIFY** whether named senders work). Use it to test and rehearse without spending money.
- First-time prompt, no money needed: from the second phone, text the first one `Rs 500 transferred`. The prompt shows that number once. After Track the text lands in the Review queue; after Ignore, a second text doesn't prompt.
- Release APK permissions: `aapt2 dump permissions build/app/outputs/flutter-apk/app-release.apk` (`aapt2` is in `Android/Sdk/build-tools/37.0.0/`). M5b is skipped, so `INTERNET` must not appear. This output is your privacy proof. **Dec 7, `m4-notifications` at `38366cf`** (release APK, 67.9 MB, not installed): `READ_SMS`, `USE_BIOMETRIC`, `USE_FINGERPRINT`, and `pk.edu.comsats.ledgr.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`, which AndroidX adds: LEDGR defines it itself, at signature level, so only LEDGR holds it, and it guards LEDGR's own unexported receivers, granting no access to anything. No `INTERNET`. The notification listener is in the release manifest, bound only through `BIND_NOTIFICATION_LISTENER_SERVICE`, which only the system holds. **Dec 9, the working tree on top of `cf5c254`** (release APK 70.6 MB, built in 14 minutes, not installed; a first attempt failed with "File modified during build" because a file changed while it ran, so the build was rerun with nothing touched): the same four permissions, no `INTERNET`, and `NotifListener` is the only service, so there is no accessibility service. This is the first release check since `fl_chart` and the removal of screen reading.
- On both phones at each milestone: grant the permission, force-stop and reboot then sync, check the lock.

---

## 7. Demo and report

- Demo from a phone or emulator loaded with corpus messages. Never show your real finances on a projector. Install over USB.
- Live moment: someone sends Rs 10 to your JazzCash during the demo, you pull to refresh, and it appears, categorised. Fallback: `adb emu sms send` on the emulator.
- Record a backup video from a debug build (release builds record as black).
- Report: corpus size and parse rate per provider, false positives, the release APK's permission list, and the channel comparison (M6: SMS vs notifications vs share/paste, with screen reading tried and dropped on Dec 8). Section 2 of this plan is your design-decisions chapter.

---

## 8. Risks

| Risk | Mitigation |
|---|---|
| SMS permission blocked on your phones | Day-1 spike on both phones; install over USB |
| Real message formats differ from samples, or change | Corpus test, review queue, paste box, Retry all; after launch, Share layout (M3) |
| One payment's SMS arrives twice (Meezan, 1 pair in 76: same TID, minutes apart) | Fixed in M2: a row is keyed on the message's own reference (date through TID, plus the direction) instead of the SMS id. A repeat of a message with no TID is still stored twice |
| Real data not seen yet: non-zero fees, balance alerts, ATM, bill payments | They land in review; add templates and fix the fee sum when exported (M2, "Waiting for real data") |
| SadaPay/NayaPay invisible until M4 | Paste box covers them meanwhile |
| Real financial data leaks (git, screenshots, slides) | Anonymise before committing; demo device with fake data |
| SQLCipher setup eats days | One-day timebox, then plain SQLite until after M3 |
| Release build behaves differently from debug | Release APK on both phones at the end of M3 |
| Deadline arrives mid-plan | Every milestone is demo-able; M3 is a complete project |
| Bank apps stop working while an accessibility service is on (found Dec 8) | Resolved: screen reading dropped (M6) |
| The notification listener is off after every kill once screen reading is gone | The user allows auto-start; catch-up from the shade when the listener connects; opening LEDGR reconnects it (M4, M6) |
| A schema change on a phone that holds a real ledger | Migrations from M6 on, with an upgrade test; never reinstall |
| MyMoney's full feature set doesn't fit before the deadline | M6a first (Add with TRANSFER, Analysis, Wallets), M6b as far as the deadline allows |

---

## Appendix A: `MainActivity.kt`

Not compiled yet; M0 is where it gets run.

```kotlin
package pk.edu.comsats.ledgr   // keep your project's package

import android.content.pm.ApplicationInfo
import android.os.Bundle
import android.provider.Telephony
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
}
```

## Appendix B: `money.dart`

Checked with `dart run --enable-asserts` against the cases below.

```dart
import 'package:intl/intl.dart';

/// "Rs. 1,250.50" → 125050 paisa. Reads the first number in [s]; null if there is none.
int? parseMinor(String s) {
  final m = RegExp(r'(\d[\d,]*)(?:\.(\d{1,2}))?').firstMatch(s);
  if (m == null) return null;
  return int.parse(m[1]!.replaceAll(',', '')) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

final _fmt = NumberFormat('#,##0.00');
String formatMinor(int minor) => 'Rs ${_fmt.format(minor / 100)}'; // double for display only

// test/money_test.dart
// expect(parseMinor('Rs. 1,250.50'), 125050);   // v1 returned null
// expect(parseMinor('Rs.500'), 50000);           // v1 returned null
// expect(parseMinor('Rs 1,250/-'), 125000);
// expect(parseMinor('Rs 0.5'), 50);
// expect(parseMinor('Rs.'), null);
```

## Appendix C: parser shape

Checked against synthetic messages: a payment SMS ending "never share your PIN/OTP" parses as a debit, an OTP is ignored, a promo returns `null`.

```dart
class Template {
  Template(this.id, this.kind, String pattern) : re = RegExp(pattern, caseSensitive: false);
  final String id;
  final String kind; // 'debit' | 'credit' | 'ignore'
  final RegExp re;   // named groups: amount (required for debit/credit), counterparty (optional)
}

class Provider {
  Provider(this.key, this.channel, this.senders, this.templates, {String? balance})
      : balance = balance == null ? null : RegExp(balance, caseSensitive: false);
  final String key;
  final String channel;           // 'sms' | 'notif' (email skipped Dec 6, screen dropped Dec 8); a bank read from both has one entry per channel
  final List<String> senders;     // SMS addresses, package names or email addresses, copied from real messages
  final List<Template> templates; // tried in order
  final RegExp? balance;          // named group: balance
}

class Parsed {
  Parsed(this.kind, this.amountMinor, {this.counterparty, this.balanceMinor});
  final String kind;
  final int amountMinor;
  final String? counterparty;
  final int? balanceMinor;
}

/// null: no template matched (goes to review if it mentions an amount).
/// kind 'ignore': OTP or promo, dropped.
Parsed? parse(Provider p, String body) {
  final text = body.replaceAll(RegExp(r'\s+'), ' ');
  for (final t in p.templates) {
    final m = t.re.firstMatch(text);
    if (m == null) continue;
    if (t.kind == 'ignore') return Parsed('ignore', 0);
    // Throws if the template has no `amount` group, so the corpus test catches it.
    final amount = parseMinor(m.namedGroup('amount')!);
    if (amount == null) continue;
    final bal = p.balance?.firstMatch(text)?.namedGroup('balance');
    return Parsed(t.kind, amount,
        counterparty: m.groupNames.contains('counterparty') ? m.namedGroup('counterparty')?.trim() : null,
        balanceMinor: bal == null ? null : parseMinor(bal));
  }
  return null;
}

// Illustrative only: write every pattern against your anonymised corpus, never from memory.
final providers = [
  Provider('jazzcash', 'sms', ['SENDER_FROM_SPIKE'], [
    // Keep ignore patterns narrow: payment SMS often end with "never share your PIN/OTP".
    Template('jc.otp', 'ignore', r'^your otp'),
    Template('jc.sent', 'debit', r'sent rs\.? ?(?<amount>[\d,]+(?:\.\d{1,2})?) to (?<counterparty>.+?) on'),
  ], balance: r'bal(?:ance)?:? rs\.? ?(?<balance>[\d,]+(?:\.\d{1,2})?)'),
];
```
