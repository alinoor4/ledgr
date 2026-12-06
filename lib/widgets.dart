import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'db.dart';
import 'money.dart';
import 'screens/edit.dart';
import 'screens/transactions.dart';
import 'theme/app_colors.dart';
import 'theme/category_icons.dart';

/// Runs [builder] on the latest value of the stream that [open] returns, with a spinner while it
/// loads and the error on screen if the database can't open. The stream is opened once, when the
/// widget is first built; to follow a changing input, give the widget a new `key`.
class Live<T> extends StatefulWidget {
  const Live(this.open, this.builder, {super.key});
  final Stream<T> Function() open;
  final Widget Function(BuildContext context, T data) builder;

  @override
  State<Live<T>> createState() => _LiveState<T>();
}

class _LiveState<T> extends State<Live<T>> {
  late final Stream<T> _stream = widget.open();

  @override
  Widget build(BuildContext context) => StreamBuilder<T>(
    stream: _stream,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('${snap.error}', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.expense)),
          ),
        );
      }
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      return widget.builder(context, snap.requireData);
    },
  );
}

/// The month containing now, as [start, next month's start).
(DateTime, DateTime) thisMonth() {
  final now = DateTime.now();
  return (DateTime(now.year, now.month), DateTime(now.year, now.month + 1));
}

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "Today, 1:20 PM", "Yesterday" or "Dec 3".
String whenLabel(DateTime t) {
  final now = DateTime.now();
  if (sameDay(t, now)) return 'Today, ${DateFormat.jm().format(t)}';
  if (sameDay(t, DateTime(now.year, now.month, now.day - 1))) return 'Yesterday';
  return DateFormat('MMM d').format(t);
}

const mutedStyle = TextStyle(color: AppColors.muted, fontSize: 13);

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: AppColors.muted),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, height: 1.4)),
        ],
      ),
    ),
  );
}

/// Lets a short body (an empty state) be pulled down to sync: a RefreshIndicator only reacts to a scrollable.
Widget pullable(Widget child) => LayoutBuilder(
  builder: (context, box) => SingleChildScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    child: SizedBox(height: box.maxHeight, child: child),
  ),
);

/// A yellow heading with a thin rule under it, and an optional action at the right.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
      child: Row(
        children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 18))),
          ?action,
        ],
      ),
    ),
  );
}

class CategoryDisc extends StatelessWidget {
  const CategoryDisc(this.category, {super.key, this.size = 40});
  final Category category;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = categoryStyles[category.icon] ?? categoryStyles['category']!;
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: style.color,
      child: Icon(style.icon, size: size * 0.55, color: Colors.white),
    );
  }
}

RoundedRectangleBorder _cardShape() =>
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.border));

/// One transaction as a flat card: category disc, title, "category · wallet · when", signed amount.
class TransactionTile extends StatelessWidget {
  const TransactionTile(this.row, {super.key});
  final TxRow row;

  @override
  Widget build(BuildContext context) {
    final t = row.tx;
    final debit = t.direction == 'debit';
    final title = t.counterparty ?? ((t.note ?? '').isNotEmpty ? t.note! : row.category.name);
    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: AppColors.card,
      shape: _cardShape(),
      child: ListTile(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditScreen(row: row))),
        leading: CategoryDisc(row.category),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${row.category.name} · ${row.wallet.name} · ${whenLabel(t.occurredAt)}',
          style: mutedStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Text(
          '${debit ? '-' : '+'}${formatMinor(t.amountMinor)}',
          style: TextStyle(color: debit ? AppColors.expense : AppColors.income, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// A wallet with its balance; tapping opens that wallet's transactions.
class WalletCard extends StatelessWidget {
  const WalletCard(this.wallet, this.balance, {super.key});
  final Wallet wallet;
  final int balance;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 8),
    elevation: 0,
    color: AppColors.card,
    shape: _cardShape(),
    child: ListTile(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TransactionsScreen(title: wallet.name, walletId: wallet.id)),
      ),
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: walletColors[wallet.provider] ?? walletColorFallback,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.account_balance_wallet, color: Colors.white),
      ),
      title: Text(wallet.name),
      subtitle: Text(
        'Balance: ${formatMinor(balance)}',
        style: TextStyle(color: balance < 0 ? AppColors.expense : AppColors.income),
      ),
    ),
  );
}
