# LEDGR

**An expense tracker for Android that fills itself in, and never leaves your phone.**

LEDGR reads the payment texts and notifications your bank and wallet apps already send. It turns them into categorised records, with no typing and no account. There is no server: the app does not have the internet permission at all.

**[⬇ Download the APK](https://github.com/alinoor4/ledgr/releases/latest/download/ledgr.apk)** · Android 7.0+ · [all releases](https://github.com/alinoor4/ledgr/releases)

> **Work in progress:** the message templates (the formats LEDGR reads) and the test corpus they're checked against are still being built. Real anonymised samples are being collected now. Until then, many payments land in the review queue instead of being recorded automatically.

<p align="center">
  <img src="docs/screenshots/records.png" width="200" alt="Records">
  <img src="docs/screenshots/analysis.png" width="200" alt="Analysis">
  <img src="docs/screenshots/budgets.png" width="200" alt="Budgets">
</p>
<p align="center">
  <img src="docs/screenshots/wallets.png" width="200" alt="Wallets">
  <img src="docs/screenshots/add.png" width="200" alt="Add a record">
  <img src="docs/screenshots/records-light.png" width="200" alt="Records in the light theme">
</p>

<sub>The screenshots show invented data. They are drawn by [tool/screenshots_test.dart](tool/screenshots_test.dart).</sub>

## Features

- **Automatic records** from bank and wallet SMS and from app notifications, synced when the app opens or you pull down.
- **Smart categories**: a merchant you recategorise once is remembered for next time.
- **Review queue**: a payment message LEDGR can't fully read waits under "needs a look". It is never guessed.
- **Records, Analysis, Budgets, Wallets, Categories**: a monthly list, charts and trends, per-category budgets, and balances.
- **Manual entry** for cash, plus income, expenses and transfers between wallets.
- **Share to LEDGR**: share an emailed receipt into the app and it opens the add form, already filled in.
- **Search and filters** across every record.
- **Backup & Restore**, CSV export, an app lock (the phone's fingerprint, PIN or pattern), a daily 9 PM reminder, and light and dark themes.

## Privacy

| | |
|---|---|
| No internet | The release APK asks for no `INTERNET` permission, so nothing can be uploaded. |
| Encrypted | The ledger is a SQLCipher database. Its key lives in the Android Keystore. |
| Read only | It reads money messages; it never sends one. One-time codes (OTPs) are skipped. |
| Your choice | SMS and notification access are both optional and asked for on first run. |

Permissions in the release APK: `READ_SMS`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED` (the reminder), and `USE_BIOMETRIC` (the lock). Notification access is granted separately, in Android's settings.

## Supported sources

Templates are a work in progress. This table will grow as real message samples come in.

| Source | Channel | Status |
|---|---|---|
| Meezan Bank | SMS (8079) | Read automatically |
| Mashreq NEO | SMS (8025) | Read automatically |
| NayaPay | Notifications | Read automatically |
| JazzCash | Notifications · SMS (8558) | Transfers out are read; other messages go to review |
| Easypaisa, SadaPay, UPaisa, HBL, UBL, MCB, Bank Alfalah, NBP, JS Bank, Bank AL Habib, HabibMetro, Standard Chartered | Notifications | Payments go to review until message formats are added |

Anything else can be added by hand, or shared into LEDGR as text.

## Install

1. [Download `ledgr.apk`](https://github.com/alinoor4/ledgr/releases/latest/download/ledgr.apk) on the phone, or build it yourself (below).
2. Open it. If Play Protect blocks it, tap **More details → Install anyway**.
3. On first run, allow SMS access and notification access for automatic records. On Android 13 and newer, allow restricted settings for LEDGR first (App info → ⋮ → Allow restricted settings).

Requires Android 7.0 or newer.

## Build from source

Requires Flutter 3.47 or newer and the Android SDK.

```bash
flutter pub get
flutter run                    # debug, on a phone connected over USB
flutter build apk --release    # build/app/outputs/flutter-apk/app-release.apk
```

The first build downloads the prebuilt SQLCipher library, so it needs the internet. The app itself never does.

## Tests

```bash
flutter test
```

The suite has 176 tests. The main one is [test/parser_test.dart](test/parser_test.dart): it runs every message in the corpus ([test/corpus.dart](test/corpus.dart)) through the parser and prints a parse rate per provider.

The corpus is a work in progress. Today it holds invented values in the real message layouts. Anonymised real samples, collected from volunteers, will replace them, and the parse rates will be measured again on those.

## How it works

```
SMS inbox ─────┐
               ├─► parser (per-provider templates) ─► categoriser ─► encrypted ledger ─► screens
Notifications ─┘          │
 (NotifListener.kt)       └─► review queue (anything not fully understood)
```

- **[lib/parser.dart](lib/parser.dart)** matches each sender or app to a provider, and its templates pull out the amount, direction and payee.
- **[lib/sync.dart](lib/sync.dart)** imports new messages once each, and pairs the two halves of a transfer between your own wallets.
- **[lib/categorise.dart](lib/categorise.dart)** checks learned merchants first, then falls back to *Other* or *Miscellaneous*.
- **[lib/db.dart](lib/db.dart)** holds the ledger (drift + SQLCipher) and its migrations.
- **[android/…/NotifListener.kt](android/app/src/main/kotlin/pk/edu/comsats/ledgr/NotifListener.kt)** queues payment notifications from the listed apps, even while LEDGR is closed.

## Project layout

```
lib/
  main.dart          app shell, tabs, drawer
  parser.dart        message templates per provider
  sync.dart          import, de-duplication, transfers
  db.dart            encrypted ledger and migrations
  backup.dart        backup and restore
  export.dart        CSV export and sample sharing
  screens/           one file per screen
  theme/             colours, theme, icons
android/app/src/main/kotlin/…/
  NotifListener.kt   notification listener
  Reminder.kt        the daily reminder
test/                unit and widget tests, message corpus
tool/                screenshot generator
docs/                project plan
```

## Releasing

Each release's notes live in [CHANGELOG.md](CHANGELOG.md).

1. Bump `version:` in `pubspec.yaml`, for example `1.0.0-beta.2+3`. The number after `+` must go up every time.
2. Add a `## 1.0.0-beta.2 — <date>` section to `CHANGELOG.md`.
3. Commit and push to `main`, then run `tool/release.sh`.

The script tests, builds and checks the APK, tags the version and publishes the GitHub Release. Its check confirms the APK is signed with the release key and asks for no internet permission. It needs `android/key.properties` and the release keystore, which are kept out of git.

## Status

This is a course project (CSC303, Mobile Application Development), and a work in progress. The app and its screens are built, as set out in the [plan](docs/LEDGR_PLAN_v2.md). The message templates and the corpus are not finished: real samples are being collected to build both, to add formats for the providers marked "review" above, and to read fees.

**Contributing samples:** never commit real messages. Raw exports belong in `private/`, which git ignores. Only anonymised samples go in `test/`.
