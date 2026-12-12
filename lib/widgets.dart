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
            child: Text(
              '${snap.error}',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.expense),
            ),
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

/// "12 days left" in [month] as of [now], "Last day", "Month ended" for a past month, "Not started" for one ahead.
String daysLeftLabel(DateTime month, DateTime now) {
  final (from, to) = monthRange(month);
  if (!now.isBefore(to)) return 'Month ended';
  if (now.isBefore(from)) return 'Not started';
  final left = DateTime(to.year, to.month, 0).day - now.day; // the days after today
  return left == 0 ? 'Last day' : '$left day${left == 1 ? '' : 's'} left';
}

/// What [month]'s budget allows a day from [now] on, and what went out a day so far, given its [limit] and what was
/// [spent]. Today counts both as a day left and as a day gone. A month that is over, or a budget used up, allows
/// nothing more; a month not started has no average yet.
({int? allowed, int? average}) perDay(DateTime month, DateTime now, {required int limit, required int spent}) {
  final (from, to) = monthRange(month);
  final days = DateTime(to.year, to.month, 0).day; // dates, not hours, so a daylight-saving change can't move them
  final left = limit - spent;
  if (now.isBefore(from)) return (allowed: left > 0 ? left ~/ days : null, average: null);
  if (!now.isBefore(to)) return (allowed: null, average: (spent / days).round());
  return (allowed: left > 0 ? left ~/ (days - now.day + 1) : null, average: (spent / now.day).round());
}

/// A rounded bar filled to [share] (0 to 1; more is shown full) with the reference's indigo-to-coral gradient.
class GradientBar extends StatelessWidget {
  const GradientBar(this.share, {super.key, this.height = 8});
  final double share;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height),
    child: Container(
      height: height,
      color: AppColors.tint,
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: share.clamp(0.0, 1.0),
        heightFactor: 1, // a DecoratedBox with no child is otherwise 0 high
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: AppColors.progress),
            borderRadius: BorderRadius.circular(height),
          ),
        ),
      ),
    ),
  );
}

/// A card of the reference's kind: white or navy, rounded, a hairline round it and, in light, a soft shadow.
BoxDecoration cardBox({double radius = 20, Color? color}) => BoxDecoration(
  color: color ?? AppColors.card,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: AppColors.border),
  boxShadow: AppColors.light ? const [BoxShadow(color: Color(0x0F1E2A4A), blurRadius: 18, offset: Offset(0, 6))] : null,
);

/// [rows] on one card, a hairline between them from [indent] (where the rows' titles start). The card has its own
/// Material, so a tapped row's ripple shows over its colour and inside its corners.
Widget groupCard(List<Widget> rows, {double indent = 68}) => Container(
  clipBehavior: Clip.antiAlias,
  decoration: cardBox(radius: 18),
  child: Material(
    type: MaterialType.transparency,
    child: Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) Divider(height: 1, indent: indent, color: AppColors.border),
          row,
        ],
      ],
    ),
  ),
);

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
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle),
            child: Icon(icon, size: 34, color: AppColors.accent),
          ),
          const SizedBox(height: 16),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, height: 1.5),
          ),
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

/// A bold heading over a group, with an optional action at the right.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text),
          ),
        ),
        ?action,
      ],
    ),
  );
}

/// One of a few choices as a row of pills, the chosen one tinted: the reference's All · Expenses · Income. A choice in
/// [fills] is filled with that colour and white text instead (the add form's red Expense). [expand] shares the width;
/// a choice in [disabled] is shown faded and can't be picked.
class PillTabs<T> extends StatelessWidget {
  const PillTabs(
    this.items,
    this.value,
    this.onChanged, {
    super.key,
    this.fills = const {},
    this.expand = false,
    this.disabled = const {},
  });
  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;
  final Map<T, Color> fills;
  final bool expand;
  final Set<T> disabled;

  Widget _pill((T, String) item) {
    final (v, label) = item;
    final on = v == value;
    final fill = on ? fills[v] : null;
    final off = disabled.contains(v);
    final pill = Semantics(
      button: true,
      selected: on,
      enabled: !off,
      child: InkWell(
        onTap: off ? null : () => onChanged(v),
        borderRadius: BorderRadius.circular(99),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          constraints: const BoxConstraints(minHeight: 36),
          alignment: Alignment.center,
          // sharing the width, a pill needs no side padding of its own: four fit a 360 dp phone
          padding: EdgeInsets.symmetric(horizontal: expand ? 4 : 14, vertical: 8),
          decoration: BoxDecoration(
            color: on ? (fill ?? AppColors.accentSoft) : null,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: on ? FontWeight.w700 : FontWeight.w600,
              color: fill != null
                  ? Colors.white
                  : (on ? AppColors.accent : AppColors.muted.withValues(alpha: off ? 0.45 : 1)),
            ),
          ),
        ),
      ),
    );
    return expand ? Expanded(child: pill) : pill;
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, children: [for (final i in items) _pill(i)]),
  );
}

/// MyMoney's `‹ December 2026 ›`, centred, with an [action] (Records' filter) at the right. The screen keeps the month
/// and rebuilds on [onChanged]; Records and Budgets use it.
class MonthBar extends StatelessWidget {
  const MonthBar(this.month, this.onChanged, {super.key, this.action});
  final DateTime month; // any day in it
  final ValueChanged<DateTime> onChanged;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox(width: 48), // as wide as the action, so the month sits in the middle
      Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: () => onChanged(DateTime(month.year, month.month - 1)),
              icon: const Icon(Icons.chevron_left),
              tooltip: 'Previous month',
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  DateFormat('MMMM yyyy').format(month),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.text),
                ),
              ),
            ),
            IconButton(
              onPressed: () => onChanged(DateTime(month.year, month.month + 1)),
              icon: const Icon(Icons.chevron_right),
              tooltip: 'Next month',
            ),
          ],
        ),
      ),
      action ?? const SizedBox(width: 48),
    ],
  );
}

/// `December 2026 ▾   ‹ ›`, Analysis's month bar: the name opens the lengths (a week, a month, 3 or 6 months, a year),
/// the arrows step by one of them.
class PeriodBar extends StatelessWidget {
  const PeriodBar(this.period, this.onChanged, {super.key});
  final Period period;
  final ValueChanged<Period> onChanged;

  @override
  Widget build(BuildContext context) {
    final length = period.kind.label.toLowerCase();
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: PopupMenuButton<PeriodKind>(
              tooltip: 'Period',
              initialValue: period.kind,
              onSelected: (k) {
                if (k != period.kind) onChanged(period.asKind(k));
              },
              itemBuilder: (context) => [
                for (final k in PeriodKind.values) PopupMenuItem(value: k, child: Text(k.label)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown, // a long label shrinks, whatever the phone's text size
                        child: Text(
                          period.label,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.text),
                        ),
                      ),
                    ),
                    Icon(Icons.expand_more, color: AppColors.muted),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          onPressed: () => onChanged(period.shift(-1)),
          icon: const Icon(Icons.chevron_left),
          tooltip: 'Previous $length',
        ),
        IconButton(
          onPressed: () => onChanged(period.shift(1)),
          icon: const Icon(Icons.chevron_right),
          tooltip: 'Next $length',
        ),
      ],
    );
  }
}

/// The balances added up, leaving out the wallets switched out of the net balance (and those with none yet).
int netBalance(Iterable<({Wallet wallet, int? balance})> list) =>
    list.fold(0, (sum, b) => b.wallet.includeInNet ? sum + (b.balance ?? 0) : sum);

/// What a credit card with [limit] has left to spend: the limit plus its [balance] (below zero by what it owes), or
/// the limit alone while no balance is known.
String creditLeft(int limit, int? balance) {
  if (balance == null) return 'Limit ${formatMinor(limit)}';
  final left = limit + balance;
  return left < 0 ? '${formatMinor(-left)} over the limit' : '${formatMinor(left)} available';
}

/// An icon in its colour, the reference's way: a pastel disc in light, a ring in dark.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, this.color, {super.key, this.size = 40, this.square = false});
  final IconData icon;
  final Color color;
  final double size;
  final bool square; // a wallet's rounded square, not a category's disc

  @override
  Widget build(BuildContext context) {
    final light = AppColors.light;
    final shape = square ? BorderRadius.circular(size * 0.3) : BorderRadius.circular(size);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: light ? 0.18 : 0.10),
        borderRadius: shape,
        border: light ? null : Border.all(color: color, width: 1.5),
      ),
      // light: the colour darkened, to stand out from its own pastel
      child: Icon(icon, size: size * 0.5, color: light ? Color.lerp(color, Colors.black, 0.35) : color),
    );
  }
}

class CategoryDisc extends StatelessWidget {
  const CategoryDisc(this.category, {super.key, this.size = 40});
  final Category category;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = categoryStyles[category.icon] ?? categoryStyles['category']!;
    return IconBadge(style.icon, style.color, size: size);
  }
}

/// One transaction as MyMoney writes it: the category disc, the category's name, the wallet (its icon and name) under it,
/// who or what it was for (if known) under that, and the signed amount (red out, green in). With [other], a transfer's
/// two legs as one row: "Transfer", "From → To" and the amount moved, unsigned. The details have the time.
class TransactionTile extends StatelessWidget {
  const TransactionTile(this.row, {super.key, this.other});
  final TxRow row;
  final TxRow? other;

  @override
  Widget build(BuildContext context) {
    final t = row.tx;
    final debit = t.direction == 'debit';
    final o = other;
    final title = o != null || row.category.type == 'both' ? 'Transfer' : row.category.name;
    final note = (t.note ?? '').isNotEmpty ? t.note : null;
    final detail = o == null ? t.counterparty ?? note : note; // a transfer's counterparty is a wallet already named
    final (wallet, where, amount, colour) = o == null
        ? (
            row.wallet,
            row.wallet.name,
            '${debit ? '-' : '+'}${formatMinor(t.amountMinor)}',
            debit ? AppColors.expense : AppColors.income,
          )
        : (
            debit ? row.wallet : o.wallet,
            debit ? '${row.wallet.name} → ${o.wallet.name}' : '${o.wallet.name} → ${row.wallet.name}',
            formatMinor(t.amountMinor),
            AppColors.text,
          );
    final look = walletLook(wallet);
    return InkWell(
      onTap: () => showRecord(context, row, other),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            CategoryDisc(row.category, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      IconBadge(look.icon, look.color, size: 20, square: true),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          where,
                          semanticsLabel: where.replaceAll(' → ', ' to '),
                          style: mutedStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mutedStyle.copyWith(fontSize: 12, fontStyle: FontStyle.italic),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              amount,
              style: TextStyle(color: colour, fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

/// How a wallet looks: the icon the user picked, else the plain wallet glyph in the colour of its provider.
({IconData icon, Color color}) walletLook(Wallet? w) =>
    walletStyles[w?.icon] ??
    (icon: Icons.account_balance_wallet, color: walletColors[w?.provider] ?? walletColorFallback);

/// A wallet's tile: a rounded square in its colour, with its icon.
class WalletIcon extends StatelessWidget {
  const WalletIcon(this.wallet, {super.key});
  final Wallet wallet;

  @override
  Widget build(BuildContext context) {
    final look = walletLook(wallet);
    return IconBadge(look.icon, look.color, size: 44, square: true);
  }
}

/// What went out of each wallet and what came in, added up from [rows] (a month's, without Transfers); every wallet in
/// [wallets] has an entry. Net flow's Wallets card reads it.
({Map<int, int> out, Map<int, int> into}) walletSums(Iterable<Wallet> wallets, Iterable<TxRow> rows) {
  final out = {for (final w in wallets) w.id: 0};
  final into = {for (final w in wallets) w.id: 0};
  for (final r in rows) {
    final sums = r.tx.direction == 'debit' ? out : into;
    sums[r.tx.walletId] = (sums[r.tx.walletId] ?? 0) + r.tx.amountMinor;
  }
  return (out: out, into: into);
}

/// A label (`This period:`) and two small pills: what went out in red, what came in in green.
class SpentReceived extends StatelessWidget {
  const SpentReceived(this.out, this.into, {super.key, this.label = 'This period:'});
  final int out;
  final int into;
  final String label;

  Widget _chip(String text, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: AppColors.tint, borderRadius: BorderRadius.circular(99)),
    child: Text(
      text,
      style: TextStyle(color: c, fontSize: 12.5, fontWeight: FontWeight.w700),
    ),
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
