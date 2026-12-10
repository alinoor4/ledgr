import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'db.dart';
import 'money.dart';
import 'period.dart';
import 'screens/detail.dart';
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
            child: Text('${snap.error}', textAlign: TextAlign.center, style: TextStyle(color: AppColors.expense)),
          ),
        );
      }
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      return widget.builder(context, snap.requireData);
    },
  );
}

/// The month containing [day], as [start, next month's start).
(DateTime, DateTime) monthRange(DateTime day) => (DateTime(day.year, day.month), DateTime(day.year, day.month + 1));

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "Today, 1:20 PM", "Yesterday" or "Dec 3".
String whenLabel(DateTime t) {
  final now = DateTime.now();
  if (sameDay(t, now)) return 'Today, ${DateFormat.jm().format(t)}';
  if (sameDay(t, DateTime(now.year, now.month, now.day - 1))) return 'Yesterday';
  return DateFormat('MMM d').format(t);
}

TextStyle get mutedStyle => TextStyle(color: AppColors.muted, fontSize: 13);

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
          Text(text, textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.4)),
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
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
      child: Row(
        children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 18))),
          ?action,
        ],
      ),
    ),
  );
}

/// `‹  December, 2026  ›`. The screen keeps the month and rebuilds on [onChanged]; Records and Budgets use it.
class MonthBar extends StatelessWidget {
  const MonthBar(this.month, this.onChanged, {super.key});
  final DateTime month; // any day in it
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      IconButton(
        onPressed: () => onChanged(DateTime(month.year, month.month - 1)),
        icon: const Icon(Icons.chevron_left),
        tooltip: 'Previous month',
      ),
      // A fixed width, so the arrows stay put as the month's name gets longer or shorter.
      SizedBox(
        width: 168,
        child: Text(
          DateFormat('MMMM, yyyy').format(month),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      IconButton(
        onPressed: () => onChanged(DateTime(month.year, month.month + 1)),
        icon: const Icon(Icons.chevron_right),
        tooltip: 'Next month',
      ),
    ],
  );
}

/// The month bar with the month's EXPENSE · INCOME · TOTAL under it, in the app bar's colour: MyMoney's head of Records
/// and Analysis. It stays put; only the page under it scrolls.
class MonthHeader extends StatelessWidget {
  const MonthHeader(this.month, this.onChanged, {super.key});
  final DateTime month; // any day in it
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final (from, to) = monthRange(month);
    return _Head(MonthBar(month, onChanged), from, to);
  }
}

/// `‹  Nov '20 – Jan '21  ›` and a funnel that picks the length (week, month, 3 months, 6 months, year): Analysis's
/// version of the month bar.
class PeriodBar extends StatelessWidget {
  const PeriodBar(this.period, this.onChanged, {super.key});
  final Period period;
  final ValueChanged<Period> onChanged;

  Future<void> _choose(BuildContext context) async {
    final kind = await showDialog<PeriodKind>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Period'),
        children: [
          for (final k in PeriodKind.values)
            ListTile(
              title: Text(k.label),
              trailing: k == period.kind ? Icon(Icons.check, color: AppColors.accent) : null,
              onTap: () => Navigator.pop(context, k),
            ),
        ],
      ),
    );
    if (kind != null && kind != period.kind) onChanged(period.asKind(kind));
  }

  @override
  Widget build(BuildContext context) {
    final length = period.kind.label.toLowerCase();
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const SizedBox(width: 48), // as wide as the funnel, so the label stays in the middle
        IconButton(
          onPressed: () => onChanged(period.shift(-1)),
          icon: const Icon(Icons.chevron_left),
          tooltip: 'Previous $length',
        ),
        SizedBox(
          width: 168,
          child: FittedBox(
            fit: BoxFit.scaleDown, // a long label shrinks, whatever the phone's text size
            child: Text(period.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
        IconButton(
          onPressed: () => onChanged(period.shift(1)),
          icon: const Icon(Icons.chevron_right),
          tooltip: 'Next $length',
        ),
        IconButton(onPressed: () => _choose(context), icon: const Icon(Icons.filter_list), tooltip: 'Period'),
      ],
    );
  }
}

/// [PeriodBar] with the period's figures under it, as [MonthHeader] has the month's.
class PeriodHeader extends StatelessWidget {
  const PeriodHeader(this.period, this.onChanged, {super.key});
  final Period period;
  final ValueChanged<Period> onChanged;

  @override
  Widget build(BuildContext context) => _Head(PeriodBar(period, onChanged), period.start, period.end);
}

/// [bar] over EXPENSE · INCOME · TOTAL from [from] up to [to], in the app bar's colour.
class _Head extends StatelessWidget {
  const _Head(this.bar, this.from, this.to);
  final Widget bar;
  final DateTime from;
  final DateTime to;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: AppColors.appBar,
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      children: [
        bar,
        Live(
          key: ValueKey((from, to)), // Live opens its stream once, so a new stretch needs a new Live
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
  );
}

/// A small label over an amount: one column of a summary strip.
class Figure extends StatelessWidget {
  const Figure(this.label, this.minor, this.color, {super.key});
  final String label;
  final int minor;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(label, style: Theme.of(context).textTheme.labelSmall),
      const SizedBox(height: 4),
      Text(
        formatMinor(minor),
        style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

/// `[ All Wallets Rs … ]` over this month's expense and income, in the app bar's colour. Transfers
/// are left out of both figures.
class AllWalletsBanner extends StatelessWidget {
  const AllWalletsBanner({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: AppColors.appBar,
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      children: [
        Live(
          () => db.watchBalances(),
          (context, list) => Text(
            '[ All Wallets ${formatMinor(list.fold(0, (sum, b) => sum + (b.balance ?? 0)))} ]',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 10),
        Live(
          () {
            final (from, to) = monthRange(DateTime.now());
            return db.watchTotals(from, to);
          },
          (context, t) => Row(
            children: [
              Expanded(child: Figure('EXPENSE SO FAR', t.expense, AppColors.expense)),
              Expanded(child: Figure('INCOME SO FAR', t.income, AppColors.income)),
            ],
          ),
        ),
      ],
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

RoundedRectangleBorder cardShape() =>
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: AppColors.border));

/// One transaction as a flat card: category disc, title, "category · wallet · when", signed amount. With [other], a
/// transfer's two legs as one card: "From → To", "Transfers · when" and the amount moved, unsigned.
class TransactionTile extends StatelessWidget {
  const TransactionTile(this.row, {super.key, this.other});
  final TxRow row;
  final TxRow? other;

  @override
  Widget build(BuildContext context) {
    final t = row.tx;
    final debit = t.direction == 'debit';
    final o = other;
    final (title, where, amount, colour) = o == null
        ? (
            t.counterparty ?? ((t.note ?? '').isNotEmpty ? t.note! : row.category.name),
            '${row.category.name} · ${row.wallet.name}',
            '${debit ? '-' : '+'}${formatMinor(t.amountMinor)}',
            debit ? AppColors.expense : AppColors.income,
          )
        : (
            debit ? '${row.wallet.name} → ${o.wallet.name}' : '${o.wallet.name} → ${row.wallet.name}',
            row.category.name,
            formatMinor(t.amountMinor),
            AppColors.text,
          );
    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: AppColors.card,
      shape: cardShape(),
      child: ListTile(
        onTap: () => showRecord(context, row, other),
        leading: CategoryDisc(row.category),
        title: Text(
          title,
          semanticsLabel: title.replaceAll(' → ', ' to '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '$where · ${whenLabel(t.occurredAt)}',
          style: mutedStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Text(
          amount,
          style: TextStyle(color: colour, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// How a wallet looks: the icon the user picked, else the plain wallet glyph in the colour of its provider.
({IconData icon, Color color}) walletLook(Wallet? w) =>
    walletStyles[w?.icon] ??
    (icon: Icons.account_balance_wallet, color: walletColors[w?.provider] ?? walletColorFallback);

/// A wallet's tile: its colour, rounded, with its icon.
class WalletIcon extends StatelessWidget {
  const WalletIcon(this.wallet, {super.key});
  final Wallet wallet;

  @override
  Widget build(BuildContext context) {
    final look = walletLook(wallet);
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: look.color, borderRadius: BorderRadius.circular(10)),
      child: Icon(look.icon, color: Colors.white),
    );
  }
}

/// What went out of each wallet and what came in, added up from [rows] (a month's, without Transfers); every wallet in
/// [wallets] has an entry. Account analysis and the Wallets tab both read it, so the two can't disagree.
({Map<int, int> out, Map<int, int> into}) walletSums(Iterable<Wallet> wallets, Iterable<TxRow> rows) {
  final out = {for (final w in wallets) w.id: 0};
  final into = {for (final w in wallets) w.id: 0};
  for (final r in rows) {
    final sums = r.tx.direction == 'debit' ? out : into;
    sums[r.tx.walletId] = (sums[r.tx.walletId] ?? 0) + r.tx.amountMinor;
  }
  return (out: out, into: into);
}

/// A label (`This period:`) and two outlined chips: what went out in red, what came in in green.
class SpentReceived extends StatelessWidget {
  const SpentReceived(this.out, this.into, {super.key, this.label = 'This period:'});
  final int out;
  final int into;
  final String label;

  Widget _chip(String text, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: c),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(text, style: TextStyle(color: c, fontSize: 13)),
  );

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(label, style: mutedStyle),
      _chip('-${formatMinor(out)}', AppColors.expense),
      _chip('+${formatMinor(into)}', AppColors.income),
    ],
  );
}
