# Changelog

Each section is the release note for that version: `tool/release.sh` publishes it as the GitHub Release page.

## 1.0.0-beta.1 — 2026-12-12

The first public beta, built for collecting message samples. The app and every screen are done. The message templates and the test corpus are still a work in progress.

### Highlights

- **Fills itself in.** Payments are read from bank and wallet SMS and from app notifications, then categorised.
- **Stays on your phone.** There is no internet permission and no account. The ledger is encrypted with a key held in the Android Keystore.
- **Never guesses.** A payment message LEDGR can't fully read waits under "needs a look" for you to confirm.

### Features

- **Records:** a monthly list grouped by day, with expense, income and total.
- **Analysis:** spending by category, income, net flow, and a six-month trend.
- **Budgets:** monthly limits per category, with what's left and a daily limit.
- **Wallets:** balances for cash, banks and mobile wallets, plus the net balance. Wallets are created automatically from your messages.
- **Categories:** separate expense and income sets, your own categories, and merchants LEDGR has learned.
- **Add form:** income, expense or transfer, with a keypad, an account and a category.
- **Share to LEDGR:** share an emailed receipt into the app to open a filled-in form.
- **Search**, filters, CSV export, **Backup & Restore**, an app lock, a daily 9 PM reminder, and light and dark themes.

### Reads automatically

| Source | Channel |
|---|---|
| Meezan Bank | SMS (8079) |
| Mashreq NEO | SMS (8025) |
| NayaPay | Notifications |
| JazzCash | Notifications (transfers out) |

Payments from JazzCash SMS (8558), Easypaisa, SadaPay, UPaisa, HBL, UBL, MCB, Bank Alfalah, NBP, JS Bank, Bank AL Habib, HabibMetro and Standard Chartered go to the review queue until their formats are added.

### Known issues

- Templates and corpus are a work in progress: many payments go to review instead of being recorded.
- Fees are not read yet. They are recorded as 0.
- Not yet tested on Android 13 or newer, where notification access needs "Allow restricted settings" first.

### Install

1. Download `ledgr.apk` below and open it on the phone. If Play Protect blocks it, tap **More details → Install anyway**.
2. On first run, allow SMS and notification access for automatic records.

Requires Android 7.0 or newer. **If you installed v0.1.0, uninstall it first.** This build is signed with LEDGR's own release key, so it can't install over the old one. Uninstalling deletes that install's records.

Updates from now on install over this version and keep your data.
