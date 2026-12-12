import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../sync.dart';
import '../theme/app_colors.dart';
import '../widgets.dart';
import 'edit.dart';
import 'search.dart';
import 'sync.dart';

/// The Records tab, laid out as MyMoney's: the month between its arrows with the filter at the right, the month's
/// expense, income and total, then its transactions by day. The balance and budget cards over the list are a
/// Preferences switch (off at first, as MyMoney has none). It is also where you check what a sync imported.
class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key});

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  DateTime _month = monthRange(DateTime.now()).$1;

  @override
  Widget build(BuildContext context) {
    final (from, to) = monthRange(_month);
    return Stack(
      children: [
        Live(
          () => db.watchPrefs(),
          (context, prefs) => Live(
            key: ValueKey(_month), // Live opens its stream once, so a new month needs a new Live
            () => db.watchTx(from: from, to: to),
            (context, rows) => ListView(
              physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96), // room for the + button over the last row
              children: [
                MonthBar(
                  _month,
                  (m) => setState(() => _month = m),
                  action: IconButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchScreen())),
                    icon: const Icon(Icons.tune),
                    tooltip: 'Filter records',
                  ),
                ),
                _Totals(monthSum(rows)),
                if (prefs.summary) ...[const SizedBox(height: 12), BalanceHero(_month), _BudgetCard(_month)],
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: EmptyState(
                      Icons.receipt_long,
                      'Nothing recorded in ${DateFormat.MMMM().format(_month)}.\n'
                      'Pull down to read new bank messages.',
                    ),
                  )
                else
                  ...dayRows(pairTransfers(rows)),
              ],
            ),
          ),
        ),
        // over the list, left of the + button, above the tab bar
        const Positioned(left: 16, right: 88, bottom: 16, child: _NeedsALook()),
      ],
    );
  }
}

/// The messages waiting in Sync's Needs a look, as a notification floating over Records; a tap opens Sync.
class _NeedsALook extends StatelessWidget {
  const _NeedsALook();

  @override
  Widget build(BuildContext context) => Live(() => db.watchReview(), (context, items) {
    if (items.isEmpty) return const SizedBox.shrink();
    final n = items.length;
    return Material(
      color: AppColors.accent,
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                const Icon(Icons.notifications_active_outlined, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    n == 1 ? '1 payment needs a look' : '$n payments need a look',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ),
                const Icon(Icons.chevron_right, color: Colors.white),
              ],
            ),
          ),
        ),
      ),
    );
  });
}

/// What [rows] (a month's) add up to as db.watchTotals counts it: Transfers and the like left out. Records works it
/// out from the rows it already has, so the strip comes with the list, not a query later.
({int expense, int income}) monthSum(Iterable<TxRow> rows) {
  var expense = 0, income = 0;
  for (final r in rows) {
    if (r.category.excludeFromTotals) continue;
    if (r.tx.direction == 'debit') {
      expense += r.tx.amountMinor;
    } else {
      income += r.tx.amountMinor;
    }
  }
  return (expense: expense, income: income);
}

/// MyMoney's strip under the month: EXPENSE, INCOME and TOTAL (what came in less what went out).
class _Totals extends StatelessWidget {
  const _Totals(this.t);
  final ({int expense, int income}) t;

  Widget _part(String label, String amount, Color colour) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: AppColors.muted),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: colour),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final net = t.income - t.expense;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      decoration: cardBox(),
      child: Row(
        children: [
          _part('EXPENSE', formatMinor(t.expense), AppColors.expense),
          _part('INCOME', formatMinor(t.income), AppColors.income),
          _part('TOTAL', formatMinor(net), net < 0 ? AppColors.expense : AppColors.income),
        ],
      ),
    );
  }
}

/// The reference's Net Balance card (on Records and Wallets): the wallets' balances added up (netBalance), then the
/// month's net, income and expenses.
class BalanceHero extends StatelessWidget {
  const BalanceHero(this.month, {super.key});
  final DateTime month;

  /// Income or Expenses on a glassy tile: an arrow disc, the label, the amount.
  Widget _part(String label, int minor, IconData icon, Color fill, Color darkAmount) {
    final light = AppColors.light;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: light ? 0.14 : 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: light ? 0.22 : 0.12)),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: light ? fill : null,
              shape: BoxShape.circle,
              border: light ? null : Border.all(color: darkAmount, width: 1.5),
            ),
            child: Icon(icon, size: 18, color: light ? Colors.white : darkAmount),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatMinor(minor),
                    style: TextStyle(
                      color: light ? Colors.white : darkAmount,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = monthRange(month);
    final light = AppColors.light;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: AppColors.hero, begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(24),
        border: light ? null : Border.all(color: const Color(0xFF3A3A66)),
        boxShadow: light ? const [BoxShadow(color: Color(0x334F46E5), blurRadius: 24, offset: Offset(0, 10))] : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Net balance', style: TextStyle(color: Colors.white, fontSize: 13)),
          const SizedBox(height: 4),
          Live(
            () => db.watchBalances(),
            (context, list) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatMinor(netBalance(list)),
                style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800),
              ),
            ),
          ),
          Live(key: ValueKey(month), () => db.watchTotals(from, to), (context, t) {
            final net = t.income - t.expense;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${net > 0 ? '+' : ''}${formatMinor(net)} in ${DateFormat.MMMM().format(month)}',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _part('Income', t.income, Icons.trending_up, AppColors.incomeFill, AppColors.income),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _part(
                        'Expenses',
                        t.expense,
                        Icons.trending_down,
                        AppColors.expenseFill,
                        AppColors.expense,
                      ),
                    ),
                  ],
                ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

/// The month's budgets added up, as a bar: only once a limit is set for it.
class _BudgetCard extends StatelessWidget {
  const _BudgetCard(this.month);
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final (from, to) = monthRange(month);
    return Live(key: ValueKey(month), () => db.watchBudgetRows(from, to), (context, rows) {
      final set = rows.where((r) => r.limit != null);
      if (set.isEmpty) return const SizedBox.shrink();
      final limit = set.fold(0, (s, r) => s + r.limit!), spent = set.fold(0, (s, r) => s + r.spent);
      final share = limit == 0 ? 1.0 : spent / limit;
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(16),
        decoration: cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Monthly budget', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                Text(
                  '${(share * 100).round()}% spent',
                  style: TextStyle(fontWeight: FontWeight.w800, color: share > 1 ? AppColors.expense : AppColors.text),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GradientBar(share),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: formatMinor(spent),
                          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.text),
                        ),
                        TextSpan(text: ' of ${formatMinor(limit)}'),
                      ],
                    ),
                    style: mutedStyle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(daysLeftLabel(month, DateTime.now()), style: mutedStyle),
              ],
            ),
          ],
        ),
      );
    });
  }
}

/// A wallet's transactions, newest first, grouped by day; [walletId] narrows it to one wallet.
class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key, required this.title, this.walletId});
  final String title;
  final int? walletId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Live(
      () => db.watchTx(walletId: walletId),
      (context, rows) => rows.isEmpty
          ? const EmptyState(Icons.receipt_long, 'No transactions yet.')
          : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), children: dayRows(pairTransfers(rows))),
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditScreen())),
      tooltip: 'Add transaction',
      child: const Icon(Icons.add),
    ),
  );
}

/// [cards] (newest first, as pairTransfers gives them: a transfer's two legs are one) as one card per day.
List<Widget> dayRows(List<(TxRow, TxRow?)> cards) {
  final days = <List<(TxRow, TxRow?)>>[];
  for (final c in cards) {
    if (days.isEmpty || !sameDay(days.last.first.$1.tx.occurredAt, c.$1.tx.occurredAt)) days.add([]);
    days.last.add(c);
  }
  return [for (final d in days) _Day(d)];
}

/// A day's records under MyMoney's header: "Dec 12, Friday".
class _Day extends StatelessWidget {
  const _Day(this.cards);
  final List<(TxRow, TxRow?)> cards;

  @override
  Widget build(BuildContext context) {
    final day = cards.first.$1.tx.occurredAt;
    // a wallet's history and a search reach back past this year
    final header = DateFormat(day.year == DateTime.now().year ? 'MMM d, EEEE' : 'MMM d, y, EEEE').format(day);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            color: AppColors.tint,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Text(
              header,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.muted),
            ),
          ),
          for (final (i, (r, other)) in cards.indexed) ...[
            if (i > 0) const Divider(indent: 68),
            TransactionTile(r, other: other),
          ],
        ],
      ),
    );
  }
}
