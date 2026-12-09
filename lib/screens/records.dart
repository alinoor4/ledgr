import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../sync.dart';
import '../theme/app_colors.dart';
import '../widgets.dart';
import 'edit.dart';

/// The Records tab: one month at a time, EXPENSE · INCOME · TOTAL over its transactions grouped by
/// day. It is also where you check what a sync imported.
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
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: AppColors.appBar, // pinned with the month bar: only the list below scrolls
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              MonthBar(_month, (m) => setState(() => _month = m)),
              Live(
                key: ValueKey(_month), // Live opens its stream once, so a new month needs a new Live
                () => db.watchTotals(from, to),
                (context, t) => Row(
                  children: [
                    Expanded(child: Figure('EXPENSE', t.expense, AppColors.expense)),
                    Expanded(child: Figure('INCOME', t.income, AppColors.income)),
                    Expanded(
                      child: Figure(
                        'TOTAL',
                        t.income - t.expense,
                        t.income < t.expense ? AppColors.expense : AppColors.income,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Live(
            key: ValueKey(_month),
            () => db.watchTx(from: from, to: to),
            (context, rows) => rows.isEmpty
                ? pullable(
                    EmptyState(
                      Icons.receipt_long,
                      'Nothing recorded in ${DateFormat.MMMM().format(_month)}.\nPull down to read new bank messages.',
                    ),
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), // room for the + button over the last row
                    children: _dayRows(rows),
                  ),
          ),
        ),
      ],
    );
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
          : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), children: _dayRows(rows)),
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditScreen())),
      tooltip: 'Add transaction',
      child: const Icon(Icons.add),
    ),
  );
}

/// The tiles for [rows] (newest first), a transfer's two legs as one, with a date heading above each new day.
List<Widget> _dayRows(List<TxRow> rows) {
  final items = <Widget>[];
  DateTime? day;
  for (final (r, other) in pairTransfers(rows)) {
    final at = r.tx.occurredAt;
    if (day == null || !sameDay(day, at)) {
      day = at;
      items.add(_DayHeader(at));
    }
    items.add(TransactionTile(r, other: other));
  }
  return items;
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.day);
  final DateTime day;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 16),
    padding: const EdgeInsets.only(bottom: 4),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Text(DateFormat('MMM dd, EEEE').format(day), style: const TextStyle(fontWeight: FontWeight.bold)),
  );
}
