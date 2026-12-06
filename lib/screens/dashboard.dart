import 'package:flutter/material.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets.dart';
import 'transactions.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.onViewAnalytics});
  final VoidCallback onViewAnalytics;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const _Banner(), // pinned: only the list below scrolls
      Expanded(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), // room for the + button over the last row
          children: [
            _Hero(onViewAnalytics),
            const SectionTitle('Wallets'),
            Live(
              () => db.watchBalances(),
              (context, list) => Column(children: [for (final b in list) WalletCard(b.wallet, b.balance)]),
            ),
            SectionTitle(
              'Recent Activity',
              action: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TransactionsScreen(title: 'Transactions')),
                ),
                child: const Text('See all'),
              ),
            ),
            Live(
              () => db.watchTx(limit: 8),
              (context, rows) => rows.isEmpty
                  ? const EmptyState(Icons.receipt_long, 'No transactions yet.\nTap + to add one.')
                  : Column(children: [for (final r in rows) TransactionTile(r)]),
            ),
          ],
        ),
      ),
    ],
  );
}

/// `[ All Wallets Rs … ]` over this month's expense and income, in the app bar's colour. Transfers
/// are left out of both figures.
class _Banner extends StatelessWidget {
  const _Banner();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: AppColors.appBar,
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      children: [
        Live(
          () => db.watchBalances(),
          (context, list) => Text(
            '[ All Wallets ${formatMinor(list.fold(0, (sum, b) => sum + b.balance))} ]',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 10),
        Live(
          () {
            final (from, to) = thisMonth();
            return db.watchTotals(from, to);
          },
          (context, t) => Row(
            children: [
              Expanded(child: _Figure('EXPENSE SO FAR', t.expense, AppColors.expense)),
              Expanded(child: _Figure('INCOME SO FAR', t.income, AppColors.income)),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.minor, this.color);
  final String label;
  final int minor;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(label, style: Theme.of(context).textTheme.labelSmall),
      const SizedBox(height: 4),
      Text(formatMinor(minor), style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.w600)),
    ],
  );
}

class _Hero extends StatelessWidget {
  const _Hero(this.onViewAnalytics);
  final VoidCallback onViewAnalytics;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Automatic. Private.', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text('Your ledger lives on this phone, encrypted, and goes nowhere else.', style: AppTheme.paragraph),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: onViewAnalytics,
          icon: const Icon(Icons.pie_chart_outline, size: 18),
          label: const Text('VIEW ANALYTICS'),
        ),
      ],
    ),
  );
}
