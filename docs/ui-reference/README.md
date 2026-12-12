# UI reference

What the M1 and M3 screens start from, and where each look comes from. The screenshots are in the four folders next to this file. MyMoney is a base, not a template: read "A base, not a copy" before building anything from it.

| Folder | What it is |
|---|---|
| `assignment2-dashboard/` | Our own Assignment-2 dashboard (from the assignment PDF; the source code is lost) |
| `mymoney-free/` | MyMoney, free: [Play Store listing](https://play.google.com/store/apps/details?id=com.raha.app.mymoney.free). Offline expense tracker, 1M+ installs, updated Aug 1, 2026 |
| `mymoney-pro/` | MyMoney Pro: [listing](https://play.google.com/store/apps/details?id=com.raha.app.mymoney.pro). $4.99, 10K+ installs. Adds themes, passcode, more icons, a smart widget and 3-month, 6-month and yearly views |
| `mymoney-pro-phone/` | 31 screenshots of MyMoney Pro 5.3 running on a phone (Dec 5–6, 2026), sorted into `onboarding/`, `menu/`, `analysis/`, `categories/`, `add-record/`, `budgets/` and `accounts/`. They show what the listings leave out: first run, the drawer, preferences, all five Analysis charts, the category editor, and the Add record, Set budget and Add account screens |

Both apps are by the same developer, and the screenshots belong to them, so every `mymoney-*` folder is git-ignored: they exist only on the laptop that saved them. The first two come from the store listings (8 per app, collected Dec 5, 2026; re-save them from the listings on another machine); nothing was taken apart. `mymoney-pro-phone/` is our own screenshots of the installed app, and it also shows account names and amounts typed into that phone, a second reason it never goes in the repo. Pro's other four store screenshots repeat the free app's Records, Budgets, Add and Categories screens in a light theme with a purple tab bar, so they are not saved.

## The colours already match

LEDGR's Assignment-2 palette (`lib/theme/app_colors.dart`) is close to MyMoney's dark theme. Sampled from `mymoney-free/5-analysis-dark.png`:

| Element | MyMoney | LEDGR `AppColors` |
|---|---|---|
| Page background | `#424242` | `background` `#424242` |
| App bar and summary strip | about `#585751` | `appBar` `#55574F` |
| Expense amounts | about `#FF8E67` | `expense` `#F4816A` |
| Income amounts | about `#83CB86` | `income` `#7BC47F` |
| Accent (wordmark, active tab) | about `#FFFF8E` | `accent` `#FFF176` (a little darker) |

So keep `AppColors` and take the layout only. `5-analysis-dark.png` is the dark reference; ignore the colours of the light screenshots (LEDGR's light theme, built Dec 10, is its own cream version of these colours, not MyMoney's light one). The `[ All Wallets Rs … ]` banner with EXPENSE SO FAR and INCOME SO FAR on our dashboard is the layout of MyMoney's Accounts tab.

## A base, not a copy

Take from MyMoney what each screen contains and how the screens connect. Make the look LEDGR's own, starting with the icons:

- **Icons.** Not MyMoney's: they are flat badges (a solid disc, a white glyph, a diagonal two-tone shade), some 80 of them in the picker, and they are its developer's artwork. Use Material icons (`Icons.*`) the way Assignment 2 already does: a flat round disc, one glyph, no shading ([3-activity.png](assignment2-dashboard/3-activity.png)). The eight seeded categories (plan Section 3): Food `restaurant`, Transport `directions_car`, Bills `receipt_long`, Shopping `shopping_bag`, Mobile `smartphone`, Transfers `swap_horiz`, Income `work`, Other `category`. Disc colours follow Assignment 2 (red Food, purple Transport, green Income, dark grey Bills); pick the rest from the same family, not MyMoney's rainbow. Store the icon as a text key in `categories.icon` and look it up in a `const` map to `Icons.*`: building an `IconData` from a stored number fails the release build's icon tree-shaking. Wallet tiles stay Assignment 2's rounded squares, one colour per provider.
- **Name and words.** LEDGR in the theme's font, no script wordmark. Tab names are MyMoney's, with Wallets for Accounts (decided Dec 6): Records, Analysis, Budgets, Wallets, Categories. Sync is in the side drawer. Write the copy for what LEDGR does: it reads your messages, so no "add your expenses" prompts.
- **Layout.** Change it wherever LEDGR's data differs: rows carry merchant, wallet chip and source icon; balances carry "as of". Where a screenshot and our needs disagree, our needs win.
- **Features.** All of MyMoney's (the user, Dec 8; plan M6 lists them in build order). "Leave out" lists only what stays out, and why.

## Pieces shared by the tabs (build once)

- **App bar:** menu icon on the left (opens the drawer, see Menu), wordmark, search icon on the right. Ours has menu, logo + LEDGR, search, lock.
- **Period bar:** `‹  January, 2021  ›` with a filter icon at the right. A month on Records and Budgets, a week on Analysis. This is the plan's month picker: one `MonthBar` widget.
- **Summary strip:** three columns, a small-caps label over an amount: EXPENSE (red), INCOME (green), TOTAL (green). Accounts and Categories swap it for `[ All Accounts $9,096.28 ]` over EXPENSE SO FAR | INCOME SO FAR. On long screens (Analysis) the app bar and period bar scroll away and the strip stays pinned at the top ([analysis/3](mymoney-pro-phone/analysis/3-expense-flow-scrolled.jpg)).
- **"+" button:** bottom right, above the tab bar. It covers the last row's amount, so leave bottom padding on every list.
- **Tab bar:** five tabs, icon over label, the active one highlighted. MyMoney has Records · Analysis · Budgets · Accounts · Categories. LEDGR uses the same five, with Wallets for Accounts (decided Dec 6); Sync is in the side drawer.

## Screens

### Records → `records` (replaces the Dashboard tab, decided Dec 6)
[1-records.png](mymoney-free/1-records.png)
- Period bar and summary strip on top, then rows grouped by day. Day header: `Jan 03, Sunday`, bold, with a rule under it.
- Row: round coloured category icon, title, amount right-aligned (red with a minus for expenses). Under the title, a small chip with the account's icon and name. A hairline between rows that starts after the icon.
- Dec 12, the user: as MyMoney, title = the category, the wallet's icon and name under it (the payee or note on a third line). Earlier: title = the merchant, second line = category, source icon (SMS, email, manual) and the wallet chip, as in our Assignment-2 Recent Activity. One `TransactionTile` for every list. The Dashboard's other pieces move: its `[ All Wallets … ]` banner and wallet cards go to Wallets, and its "Automatic. Private." card becomes this tab's empty state.

### Add / edit → `edit`
[4-add-record.png](mymoney-free/4-add-record.png), and on a phone [the screen](mymoney-pro-phone/add-record/1-add-record.jpg), [the date picker](mymoney-pro-phone/add-record/2-date-picker.jpg), [the time picker as a clock](mymoney-pro-phone/add-record/3-time-clock.jpg) and [typed](mymoney-pro-phone/add-record/4-time-type-in.jpg)
- Full screen, no tab bar. `✕ CANCEL` top left, `✓ SAVE` top right.
- Type switch `INCOME | EXPENSE | TRANSFER`: the selected one has a tick and dark text, the others are muted.
- Two outlined buttons side by side, each with its label above (Account, Category) and an icon and a name inside, which repeats the label until you choose. Tapping opens a picker (not shown in the listing or the phone shots).
- A large multi-line note field. Then the amount: very large, right-aligned, with a backspace icon at its right.
- A 4 × 4 keypad: an operator column (`+ − × ÷`, tinted), the digits, `.` and `=`. The last row holds the date and the time, each tappable: the stock Material date picker (a month grid, `CANCEL` / `OK`) and time picker (a clock dial, with a keyboard icon that switches to typing the hour, minute and AM/PM). `showDatePicker` and `showTimePicker`, themed by `AppTheme`, are enough.
- For LEDGR: this form is also what the review queue and "Paste a message" open, prefilled. Use two types (expense, income): in the plan Transfers is a category, not a type. Dec 8: MyMoney's TRANSFER type comes too (plan M6), saved as two linked rows in Transfers, one per wallet. The amount ends up as integer paisa. Built Dec 8 with the whole keypad: `evalMinor` works out `+ − × ÷ =`.

### Analysis → `analysis`
[2-analysis-overview.png](mymoney-free/2-analysis-overview.png), [5-analysis-dark.png](mymoney-free/5-analysis-dark.png), [6-analysis-flow.png](mymoney-free/6-analysis-flow.png), Pro's [3-month range](mymoney-pro/1-analysis-3-months.png), and all five modes in [mymoney-pro-phone/analysis/](mymoney-pro-phone/analysis/)
- Period bar and summary strip, then an outlined dropdown button (`EXPENSE OVERVIEW`) that switches the chart. It has five entries: expense overview, expense flow, income overview, income flow and account analysis.
- **Overview** ([expense](mymoney-pro-phone/analysis/1-expense-overview.jpg), [income](mymoney-pro-phone/analysis/4-income-overview.jpg)): a donut with "Expenses" in the hole, a tooltip on the tapped slice ("Bills 30.80%") and a legend on the right. Under it, one row per category: round icon, name, amount in red (green for income), a horizontal bar, the percentage at the far right.
- **Flow** ([expense](mymoney-pro-phone/analysis/2-expense-flow.jpg), [income](mymoney-pro-phone/analysis/5-income-flow.jpg)): a smooth line with a faded area under it, hollow dots on the days, four horizontal grid lines with amounts, and a crosshair with a tooltip ("Jan 07 $95.00"). Below it a month calendar, Sun to Sat: the date small and grey in each cell, the day's total under it (red for expense, green for income, `.` for an empty day, `k` for thousands).
- **Account analysis** ([chart](mymoney-pro-phone/analysis/7-accounts.jpg), [rows](mymoney-pro-phone/analysis/8-accounts-scrolled.jpg)): a grouped bar chart with one pair of bars per account (expense orange, income green) and slanted labels. Under it, a row per account: icon tile, name, then `This period:` and two outlined chips, expense in red and income in green.
- Plan v2, M3: "spend by category as horizontal bars" and "spend vs income for the last 6 months" with built-in widgets. The category rows with bars are exactly the first one and need no package. The donut and the line need `fl_chart`, which the plan says to add only if you want this look. Decided Dec 6: M3 uses bars only, so no `fl_chart`. Dec 8: M6 builds all five charts, with `fl_chart`. Built Dec 9, with the tap details (a tapped donut slice grows and names itself in the hole; the line's tooltip shows the day and its total) and, a day later, the periods (a week, 3 and 6 months, a year, from the funnel icon at the right of the period bar; plan M6, item 2); LEDGR's "Last 6 months" is a sixth menu entry.
- The two-chip row suits the Wallets cards (spent and received this month); built Dec 9 for both Analysis and Wallets, worked out in Dart from the month's rows (`walletSums`, Transfers left out). The calendar and the account bar chart are built too (plan M6, item 2).

### Budgets → `budgets`
[3-budgets.png](mymoney-free/3-budgets.png), and the set-budget dialog on a phone: [1-set-budget.jpg](mymoney-pro-phone/budgets/1-set-budget.jpg)
- Month bar, then TOTAL BUDGET | TOTAL SPENT (spent in red).
- "Budgeted categories: Jan, 2021": one card per category with the icon, name, a `…` menu and the lines Limit / Spent / Remaining. A green flag at the right shows the limit, and a full-width progress bar sits below. The bar is green while under the limit and fades to red near the end. When the limit is passed it turns all red, Spent goes red, and "*Limit exceeded" appears under it.
- "Not budgeted this month": icon, name and an outlined `SET BUDGET` button.
- **Set budget dialog:** opened by `SET BUDGET`: the category (icon and name in an outlined box), a `Limit` field with a number keyboard, the line `Month: December, 2026`, then `CANCEL` and `SET`.
- For LEDGR (built Dec 9 night; the user chose per-month limits): a limit belongs to the month on the bar, so the dialog keeps its `Month:` line and a month starts with no limits. The "(Jan, 2021)" label is skipped because the month bar says it. Only expense categories are listed. Use the plan's colour steps at 80% and 100% instead of the gradient. Since the Dec 12 remake (look from `MyMoney_Pro_Redesigned_Screens/04`): a gauge card for the month's limits, then "Category budgets" and "Not budgeted"; a tap on a card opens its limit with Remove, so the cards have no `…` menu.

### Accounts → `wallets`
[7-accounts.png](mymoney-free/7-accounts.png), and the add dialog on a phone: [1-add-account.jpg](mymoney-pro-phone/accounts/1-add-account.jpg)
- The `[ All Accounts … ]` banner and strip, a heading "Accounts", then cards: rounded outline, tinted fill, a square icon tile, the name, "Balance:" in green, a `…` menu. An outlined `ADD NEW ACCOUNT` button sits under the list.
- **Add new account dialog:** `Initial amount` (with the note "Initial amount will not be reflected in analysis"), `Name`, an `Icon` row of five (cash, card, piggy bank, Mastercard, VISA), then `CANCEL` and `SAVE`.
- For LEDGR: this is our Assignment-2 Wallets list (a coloured tile per provider). Add "as of <date>" to each balance, since it is the balance quoted in the wallet's latest message. Tapping a card opens that wallet's transactions. Wallets are created from messages and, since Dec 9, by ADD NEW WALLET (plan M6, item 3). The dialog is copied: its Initial amount is our `openingBalanceMinor`, which stays out of the income and expense totals the same way, then Name, then the icons (seven Material icons in place of MyMoney's five pictures). Each card also shows spent and received this month as two chips under it. **Since the Dec 12 remake** (look from `MyMoney_Pro_Redesigned_Screens/06`, schema 4): the tab opens with Records' balance card; a card shows the name and balance, with its kind, the "as of" date, a credit card's room left and "Not in net balance" under them (the month's chips moved out: Net flow's Wallets card has them); Add and Edit are a page with the initial amount ("Amount owed" for a credit card), name, six types (Bank, Mobile wallet, Cash, Credit card, Savings, Investment), a credit limit for a card, notes, "Include in net balance" and the icon row.

### Menu → the app bar's menu icon
[drawer](mymoney-pro-phone/menu/1-drawer.jpg), [preferences](mymoney-pro-phone/menu/2-preferences.jpg)
- **Drawer:** a header (app name, version), a rule, Preferences on its own, then two groups with a small grey title: Management (Export records, Backup & Restore, Delete & Reset) and Application (Like, Help, Feedback). Each row is an outlined icon and a label.
- **Preferences:** a list in sections with yellow titles (Appearance, Security, Notification). Each row is a title with its current value in grey underneath; switches sit on the right.
- For LEDGR: keep the drawer's shape, with Export CSV and About / privacy (both M3) and, from M6 (Dec 8), Backup & Restore and Delete & Reset (built Dec 10, grouped under Management and Application; no version number in the header, and no Like, Help or Feedback). Preferences exists since Dec 6 (the optional lock); M6 adds MyMoney's Appearance (a light theme, decimals) and Notification (a daily reminder) sections (built Dec 10; the theme is Dark, Light or System default, and Dark unless changed). **Since the Dec 12 remake** (no mockup of Preferences; the rows follow `MyMoney_Pro_Redesigned_Screens/08`'s drawer): a card per section with an outline icon on each row, and the theme as Dark · Light · System pills on the page instead of a dialog.

### First run → the plan's first-run prompts (M2)
[currency](mymoney-pro-phone/onboarding/1-currency.jpg), [usage stats](mymoney-pro-phone/onboarding/2-usage-stats.jpg), [reminder](mymoney-pro-phone/onboarding/4-reminder.jpg), [tutorial](mymoney-pro-phone/onboarding/5-tutorial.jpg)
- A full-screen wizard: a title, one choice, an `(i)` note under it, `BACK` bottom left and `NEXT >` bottom right (`START >` on the step with the Terms & Privacy line). Steps: a currency list, a usage-statistics switch, a reminder switch. Then a "Learn the basics" dialog (`SKIP` / `OK`, "2/3") over the empty Records screen. `3-pro-migration.jpg` is a free-to-Pro import spinner: ignore it.
- For LEDGR: PKR only, so no currency step; the reminder lives in Preferences (M6), not here. **No usage-statistics step either: LEDGR collects nothing, so that screen can say so.** What the plan needs instead (M2): the one-paragraph SMS permission screen and "Import the last 6 months?". Use the wizard's layout for both. Skip the tutorial overlay; the empty states do that job. Built Dec 10 as four pages: what LEDGR is, SMS access, the six months, and notification access (plan M6, item 8). **Since the Dec 12 remake** (look from `MyMoney_Pro_Redesigned_Screens/07`): a "Step N of 4" chip, an icon on a soft disc, the centred question, its control on a card, and Back beside a full-width Next (Finish on the last page).

### Categories tab and editor → `categories` (M3, decided Dec 6)
[edit, with keyboard](mymoney-pro-phone/categories/icons-1-keyboard.jpg), [add](mymoney-pro-phone/categories/add-category.jpg), and the rest of its icon picker in [mymoney-pro-phone/categories/](mymoney-pro-phone/categories/) (`icons-1` to `icons-9`)
- A dialog over the Categories tab (behind it: "Income categories" and "Expense categories" headings, a row per category with its disc, name and a `…` menu): in Add only, a `Type:` switch (`INCOME | EXPENSE`), then a `Name` field, an `Icon` grid of two rows of five that scrolls sideways (the chosen icon gets a highlighted square; the last page is plain colour discs), then outlined `CANCEL` and `SAVE`.
- For LEDGR (the tab itself is [8-categories.png](mymoney-free/8-categories.png)): one list under the `[ All Wallets … ]` banner, not Income and Expense (LEDGR keeps the direction on the transaction, so no schema change and no `Type:` switch in the dialog), each row with this month's total, and the + button. The eight seeded categories can be neither renamed nor deleted (the categoriser and the add form find them by name); the user's own can be both. Icons come from the Material set: extend `categoryStyles` by about a dozen (rent, health, education, travel...) and choose from those in the dialog, not from the pictures' badges (see "A base, not a copy"). Below the list, a "Learned merchants" section (merchant → category, a delete icon each): the only way to undo "Always use this category". Plan M3 has the details. Dec 8: M6 adds MyMoney's Income and Expense sections and the `Type:` switch (a category type column, in the M6 migration). **Built Dec 9 night (schema 3):** the sections are "Income categories", "Expense categories" and, for Transfers, "Between your wallets"; the `Type:` switch (INCOME | EXPENSE, expense by default) is in the Add dialog only. **Since the Dec 12 remake** (look from `MyMoney_Pro_Redesigned_Screens/05`): no banner; Expense · Income tabs, each listing its own categories and then Transfers on one card, with "+ Add category" by the heading (the + button is gone) and Learned merchants on a card below. Add and Edit are a page: the type (Add only, starting on the tab's), the name and a six-wide grid of the icons. Left out: the inline create card, colour circles, icon search, filter chips and labels, and "Active Categories (N total)".

## Leave out

Since Dec 8 (the user: "re build my money fully") everything else MyMoney has is in plan M6, in build order. These stay out unless the user says otherwise:

| MyMoney has | Why not |
|---|---|
| Passcode pad ([3-passcode.png](mymoney-pro/3-passcode.png)) | The lock uses the phone's own PIN, pattern or fingerprint (`local_auth`); since Dec 12 its screen takes `MyMoney_Pro_Redesigned_Screens/09`'s dark gradient, without the pad |
| Usage-statistics and crash-report opt-in ([onboarding/2](mymoney-pro-phone/onboarding/2-usage-stats.jpg)) | LEDGR collects nothing and ships no analytics or crash-reporting package |
| Currency and currency position ([menu/2](mymoney-pro-phone/menu/2-preferences.jpg)) | The parser reads rupees only, so a symbol setting would be cosmetic |
| The "Learn the basics" overlay | The empty states do the teaching |
| Like, Help and Feedback in the drawer | No store listing to send people to |

## Still not shown anywhere

The account and category pickers on Add, filter, search, a record's detail view and the `…` menus. (The drawer, preferences, first run, category editor, Add record screen with its date and time pickers, Set budget dialog and Add account dialog are now in `mymoney-pro-phone/`.) To add the rest, screenshot the installed app into a new folder under `mymoney-pro-phone/`.

LEDGR's search, filter and detail view were built on Dec 10 without them, in its own style (plan M6, item 5), and its `…` menus are on Wallets and Categories (Budgets dropped its own on Dec 12). Compare them if MyMoney's are ever screenshotted.
