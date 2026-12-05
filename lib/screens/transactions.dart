import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../theme/app_colors.dart';
import '../widgets.dart';
import 'edit.dart';

/// Every transaction, newest first, grouped by day; [walletId] narrows it to one wallet.
class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key, required this.title, this.walletId});
  final String title;
  final int? walletId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Live(
      () => db.watchTx(walletId: walletId),
      (context, rows) {
        if (rows.isEmpty) return const EmptyState(Icons.receipt_long, 'No transactions yet.');
        final items = <Widget>[];
        DateTime? day;
        for (final r in rows) {
          final at = r.tx.occurredAt;
          if (day == null || !sameDay(day, at)) {
            day = at;
            items.add(_DayHeader(at));
          }
          items.add(TransactionTile(r));
        }
        return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), children: items);
      },
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditScreen())),
      tooltip: 'Add transaction',
      child: const Icon(Icons.add),
    ),
  );
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.day);
  final DateTime day;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 16),
    padding: const EdgeInsets.only(bottom: 4),
    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
    child: Text(DateFormat('MMM dd, EEEE').format(day), style: const TextStyle(fontWeight: FontWeight.bold)),
  );
}
