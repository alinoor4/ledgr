import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../period.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';

/// MyMoney's Analysis in the reference's layout, for a period (a week, a month, 3 or 6 months, a year). Expense and
/// Income: the total against the period before, a donut by category, the last six months, each category's share, then
/// each day as a line and a calendar (each month's total, for longer periods). Net flow: what was kept, the last six
/// months and each wallet. Transfers are left out of every figure; the charts' doubles are for drawing only.
class AnalysisScreen extends StatefulWidget {
  const AnalysisScreen({super.key});

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  // shortcut: the period is this tab's own; MyMoney may share one across its tabs (its funnel dialog isn't in the
  // screenshots yet), so look at that before giving Records and Budgets the same bar.
  var _period = Period.of(PeriodKind.month, DateTime.now());
  var _page = 'debit'; // a direction, or 'net' for Net flow

  @override
  Widget build(BuildContext context) {
    final previous = _period.previous(DateTime.now());
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(), // so a short page can still be pulled to sync
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        PillTabs<String>(
          const [('debit', 'Expense'), ('credit', 'Income'), ('net', 'Net flow')],
          _page,
          (p) => setState(() => _page = p),
          fills: {'debit': AppColors.expensePill, 'credit': AppColors.incomePill, 'net': AppColors.primary},
          expand: true,
        ),
        const SizedBox(height: 8),
        PeriodBar(_period, (p) => setState(() => _period = p)),
        // One query for both stretches: the earlier one ends where this period starts.
        // shortcut: the earlier rows are loaded only to be added up (a year's view reads two years), so if a ledger
        // gets big enough for that to show, total the earlier stretch with watchTotals instead.
        Live(key: ValueKey(_period), () => db.watchTx(from: previous.start, to: _period.end), (context, all) {
          final rows = <TxRow>[];
          final earlier = <TxRow>[];
          for (final r in all) {
            if (r.category.excludeFromTotals) continue;
            if (!r.tx.occurredAt.isBefore(_period.start)) {
              rows.add(r);
            } else if (r.tx.occurredAt.isBefore(previous.end)) {
              earlier.add(r);
            }
          }
          return _page == 'net' ? _net(rows) : _side(rows, earlier, partly: previous.partial);
        }),
      ],
    );
  }

  /// Expense or Income: [rows] are the period's, [earlier] the stretch it is compared with.
  Widget _side(List<TxRow> rows, List<TxRow> earlier, {required bool partly}) {
    final debit = _page == 'debit';
    List<TxRow> mine(List<TxRow> all) => [
      for (final r in all)
        if (r.tx.direction == _page) r,
    ];
    final own = mine(rows);
    final total = _sum(own);
    final before = _period.shift(-1).phrase;
    final vs = DateTime.now().isBefore(_period.start)
        ? null // a period ahead has nothing in it to compare yet
        : comparison(total, _sum(mine(earlier)), debit: debit, against: partly ? 'the same days of $before' : before);
    final byCategory = <Category, int>{};
    for (final r in own) {
      byCategory.update(r.category, (s) => s + r.tx.amountMinor, ifAbsent: () => r.tx.amountMinor);
    }
    final sorted = byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final last = _period.lastDay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Headline(
          formatMinor(total),
          debit ? AppColors.expense : AppColors.income,
          vs == null
              ? null
              : Text(
                  vs.text,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: switch (vs.good) {
                      true => AppColors.income,
                      false => AppColors.expense,
                      null => AppColors.muted,
                    },
                  ),
                ),
        ),
        if (total == 0)
          EmptyState(Icons.donut_large, '${debit ? 'No spending' : 'No income'} in ${_period.phrase}.')
        else ...[
          _Donut(
            sorted,
            total,
            debit: debit,
            key: ValueKey(_page),
          ), // a slice tapped on one side isn't kept on the other
          const SizedBox(height: 20),
          Live(
            key: ValueKey(last),
            () => db.watchMonthly(DateTime(last.year, last.month), 6),
            (context, s) => _Trend(s, debit: debit),
          ),
          const SectionTitle('Category breakdown'),
          for (final e in sorted) _ShareRow(e.key, e.value, total, debit: debit),
          SectionTitle(debit ? 'Spending by day' : 'Income by day'),
          _Flow(_period, own, debit: debit),
        ],
      ],
    );
  }

  /// Net flow: what was kept of what came in, then the last six months and each wallet.
  Widget _net(List<TxRow> rows) {
    final income = _sum([
      for (final r in rows)
        if (r.tx.direction == 'credit') r,
    ]);
    final expense = _sum(rows) - income;
    final net = income - expense;
    final last = _period.lastDay;
    final muted = TextStyle(color: AppColors.muted, fontWeight: FontWeight.w500);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Headline(
          '${net > 0 ? '+' : ''}${formatMinor(net)}',
          net < 0 ? AppColors.expense : (net > 0 ? AppColors.income : AppColors.text),
          Text.rich(
            TextSpan(
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              children: [
                TextSpan(text: 'Income ', style: muted),
                TextSpan(
                  text: formatMinor(income),
                  style: TextStyle(color: AppColors.income),
                ),
                TextSpan(text: '   •   Expenses ', style: muted),
                TextSpan(
                  text: formatMinor(expense),
                  style: TextStyle(color: AppColors.expense),
                ),
              ],
            ),
          ),
        ),
        const SectionTitle('Last 6 months'),
        Live(
          key: ValueKey(last),
          () => db.watchMonthly(DateTime(last.year, last.month), 6),
          (context, s) => _Months(s),
        ),
        const SectionTitle('Wallets'),
        Live(() => db.select(db.wallets).watch(), (context, wallets) => _Accounts(wallets, rows)),
      ],
    );
  }
}

/// The line under a total: "−8.4% vs November" or "No change vs November", and whether that is good news (less spent,
/// or more received; null for no change). Null when [before] is 0: there is nothing to measure against.
({String text, bool? good})? comparison(int now, int before, {required bool debit, required String against}) {
  if (before == 0) return null;
  final p = (1000 * (now - before) / before).round() / 10; // percent, to one decimal
  if (p == 0) return (text: 'No change vs $against', good: null);
  return (text: '${p > 0 ? '+' : '−'}${p.abs().toStringAsFixed(1)}% vs $against', good: debit ? p < 0 : p > 0);
}

int _sum(Iterable<TxRow> rows) => rows.fold(0, (s, r) => s + r.tx.amountMinor);

Color _colour(Category c) => (categoryStyles[c.icon] ?? categoryStyles['category']!).color;

/// Rupees for an axis or a calendar day: "550", "9.7K". Without decimals, "40" and not "40.5".
String _compact(num rupees) =>
    NumberFormat.compact().format(showDecimals || rupees.abs() >= 1000 ? rupees : rupees.round());

/// A chart a screen reader skips with one line: the same figures are listed under it.
Widget _chart(String label, Widget chart) => Semantics(
  label: label,
  child: ExcludeSemantics(child: chart),
);

/// A page's figure, large, over a line about it.
class _Headline extends StatelessWidget {
  const _Headline(this.amount, this.colour, this.below);
  final String amount;
  final Color colour;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown, // a big sum shrinks, not overflows
          alignment: Alignment.centerLeft,
          child: Text(
            amount,
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: colour),
          ),
        ),
        const SizedBox(height: 2),
        ?below,
      ],
    ),
  );
}

/// The categories as a donut beside their names. Tapping a slice names it in the middle with its share; tapping it
/// again, or the empty middle, clears it.
class _Donut extends StatefulWidget {
  const _Donut(this.sorted, this.total, {super.key, required this.debit});
  final List<MapEntry<Category, int>> sorted; // biggest first
  final int total;
  final bool debit;

  @override
  State<_Donut> createState() => _DonutState();
}

class _DonutState extends State<_Donut> {
  int? _touched; // a slice's place in sorted; the list can change under it, so it is checked when used

  @override
  Widget build(BuildContext context) {
    final sorted = widget.sorted;
    final picked = _touched != null && _touched! < sorted.length ? sorted[_touched!] : null;
    return _chart(
      '${widget.debit ? 'Spending' : 'Income'} by category, as a donut; each category is listed below',
      Row(
        children: [
          SizedBox.square(
            dimension: 170,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    sections: [
                      for (final (i, e) in sorted.indexed)
                        PieChartSectionData(
                          value: e.value.toDouble(),
                          color: _colour(e.key),
                          radius: i == _touched ? 38 : 32,
                          showTitle: false,
                        ),
                    ],
                    centerSpaceRadius: 52,
                    sectionsSpace: sorted.length > 1 ? 2 : 0, // a hairline between slices; one category is a whole ring
                    startDegreeOffset: -90,
                    pieTouchData: PieTouchData(
                      touchCallback: (event, response) {
                        if (event is! FlTapUpEvent) return;
                        final i = response?.touchedSection?.touchedSectionIndex ?? -1; // -1: not on a slice
                        setState(() => _touched = i < 0 || i == _touched ? null : i);
                      },
                    ),
                  ),
                ),
                SizedBox(
                  width: 92,
                  child: picked == null
                      ? Text(
                          widget.debit ? 'Expenses' : 'Income',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.muted),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              picked.key.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.muted),
                            ),
                            Text(
                              '${(100 * picked.value / widget.total).toStringAsFixed(1)}%',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.text),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in sorted)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(color: _colour(e.key), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            e.key.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The page's side in each of the six months up to the period's last, as small bars; the last month's in colour.
class _Trend extends StatelessWidget {
  const _Trend(this.series, {required this.debit});
  final List<({DateTime month, int expense, int income})> series; // oldest first
  final bool debit;

  @override
  Widget build(BuildContext context) {
    final sums = [for (final s in series) debit ? s.expense : s.income];
    final top = sums.fold(0, max);
    final fill = debit ? AppColors.expenseFill : AppColors.incomeFill;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: cardBox(radius: 18),
      child: _chart(
        '${debit ? 'Spent' : 'Received'} in each of the last six months: '
        '${[for (final (i, s) in series.indexed) '${DateFormat.MMMM().format(s.month)} ${formatMinor(sums[i])}'].join(', ')}',
        Row(
          children: [
            Expanded(
              child: Text(
                'Monthly trend',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
              ),
            ),
            for (final (i, s) in series.indexed)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Column(
                  children: [
                    Container(
                      width: 18,
                      height: 44,
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        height: 4 + 40 * (top == 0 ? 0 : sums[i] / top), // a stub for a month with nothing
                        decoration: BoxDecoration(
                          color: i == series.length - 1 ? fill : fill.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      DateFormat.MMM().format(s.month),
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A category's total, then a bar of its share in its colour, and the share.
class _ShareRow extends StatelessWidget {
  const _ShareRow(this.category, this.amount, this.total, {required this.debit});
  final Category category;
  final int amount;
  final int total;
  final bool debit;

  @override
  Widget build(BuildContext context) {
    final share = amount / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          CategoryDisc(category),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        category.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.text),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${debit ? '-' : '+'}${formatMinor(amount)}',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: debit ? AppColors.text : AppColors.income,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: LinearProgressIndicator(
                        value: share,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(6),
                        color: _colour(category),
                        backgroundColor: AppColors.tint,
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${(100 * share).toStringAsFixed(1)}%',
                        textAlign: TextAlign.end,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.muted),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Each day's total of [rows] (never empty) as a line over [period], then what the days came to: a calendar for a week
/// or a month, each month's total for anything longer.
class _Flow extends StatelessWidget {
  const _Flow(this.period, this.rows, {required this.debit});
  final Period period;
  final List<TxRow> rows; // one direction's
  final bool debit;

  /// Whether the axis names the [x]th day (the first is 1): MyMoney's three for a week; the 1st and every 7th day of
  /// a month; for longer, the 1st of each month (of every other month in a year).
  bool _named(int x) {
    if (x < 1 || x > period.days) return false;
    final date = period.day(x - 1);
    return switch (period.kind) {
      PeriodKind.week => (x - 1) % 3 == 0,
      PeriodKind.month => x == 1 || x % 7 == 0,
      PeriodKind.year => date.day == 1 && date.month.isOdd,
      _ => date.day == 1,
    };
  }

  @override
  Widget build(BuildContext context) {
    final days = period.days;
    final perDay = List.filled(days + 1, 0); // by day of the period, the first being 1; [0] stays 0
    for (final r in rows) {
      perDay[period.offsetOf(r.tx.occurredAt) + 1] += r.tx.amountMinor;
    }
    final top = perDay.reduce(max) / 100 * 1.1; // headroom over the highest day
    final colour = debit ? AppColors.expenseFill : AppColors.incomeFill;
    final small = TextStyle(fontSize: 10.5, color: AppColors.muted);
    final axisDay = days > 31 ? DateFormat.MMM() : DateFormat('MMM d'); // months only, when days would crowd
    final calendar = period.kind == PeriodKind.week || period.kind == PeriodKind.month;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 20, 16, 12),
      decoration: cardBox(radius: 18),
      child: Column(
        children: [
          _chart(
            '${debit ? 'Spending' : 'Income'} per day, as a line; '
            '${calendar ? 'each day is in the calendar' : 'each month is listed'} below',
            SizedBox(
              height: 200,
              child: LineChart(
                LineChartData(
                  minX: 1,
                  maxX: days.toDouble(),
                  minY: 0,
                  maxY: top,
                  lineBarsData: [
                    LineChartBarData(
                      spots: [for (var d = 1; d <= days; d++) FlSpot(d.toDouble(), perDay[d] / 100)],
                      color: colour,
                      barWidth: 2.5,
                      dotData: FlDotData(
                        show: days <= 35, // a dot a day would hide a longer line
                        checkToShowDot: (spot, _) => spot.y > 0, // only the days something happened
                        getDotPainter: (_, _, _, _) =>
                            FlDotCirclePainter(radius: 3, color: AppColors.card, strokeWidth: 1.5, strokeColor: colour),
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [colour.withValues(alpha: 0.28), colour.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                  ],
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 52,
                        interval: top / 3,
                        getTitlesWidget: (v, meta) => Text('Rs ${_compact(v)}', style: small),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        interval: 1, // asked about each day; _named picks (fl_chart counts from 0, not from minX)
                        getTitlesWidget: (v, meta) => _named(v.toInt())
                            ? Text(axisDay.format(period.day(v.toInt() - 1)), style: small)
                            : const SizedBox.shrink(),
                      ),
                    ),
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                  ),
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: top / 3,
                    getDrawingHorizontalLine: (_) => FlLine(color: AppColors.border, strokeWidth: 1, dashArray: [4, 4]),
                  ),
                  borderData: FlBorderData(show: false),
                  // A tap on the line names the day and its total, as MyMoney's tooltip does.
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => AppColors.text,
                      tooltipBorderRadius: BorderRadius.circular(10),
                      getTooltipItems: (spots) => [
                        for (final s in spots)
                          LineTooltipItem(
                            '${DateFormat('MMM d').format(period.day(s.x.toInt() - 1))}\n'
                            '${formatMinor(perDay[s.x.toInt()])}',
                            // painted, not a Text, so it doesn't get the theme's font by itself
                            TextStyle(
                              fontFamily: AppTheme.font,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.card,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (calendar) _Calendar(period, perDay, debit: debit) else _MonthTotals(period, perDay, debit: debit),
        ],
      ),
    );
  }
}

/// A week or a month as weeks, Sunday first, each day with what [perDay] says it came to.
class _Calendar extends StatelessWidget {
  const _Calendar(this.period, this.perDay, {required this.debit});
  final Period period;
  final List<int> perDay; // by day of the period, the first being 1
  final bool debit;

  Widget _day(int? x) {
    if (x == null) return const SizedBox(height: 50);
    final minor = perDay[x];
    final date = period.day(x - 1);
    final label = DateFormat.MMMd().format(date);
    final colour = debit ? AppColors.expense : AppColors.income;
    return Semantics(
      label: minor == 0 ? label : '$label, ${debit ? 'spent' : 'received'} ${formatMinor(minor)}',
      excludeSemantics: true,
      child: Container(
        height: 46,
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.fromLTRB(2, 5, 2, 4),
        decoration: minor == 0
            ? null
            : BoxDecoration(color: colour.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
        child: Column(
          children: [
            Text(
              '${date.day}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: minor == 0 ? AppColors.muted : AppColors.text,
              ),
            ),
            const Spacer(),
            if (minor > 0)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${debit ? '-' : '+'}${_compact(minor / 100)}',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: colour),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lead = period.start.weekday % 7; // empty cells before the first day: Sunday is weekday 7
    final cells = <int?>[for (var i = 0; i < lead; i++) null, for (var x = 1; x < perDay.length; x++) x];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    return Table(
      children: [
        TableRow(
          children: [
            for (final d in const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Center(
                  child: Text(
                    d,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted),
                  ),
                ),
              ),
          ],
        ),
        for (var w = 0; w < cells.length; w += 7)
          TableRow(children: [for (final d in cells.sublist(w, w + 7)) _day(d)]),
      ],
    );
  }
}

/// What [perDay] came to in each month a 3-month, 6-month or year period touches: too many days for a calendar.
class _MonthTotals extends StatelessWidget {
  const _MonthTotals(this.period, this.perDay, {required this.debit});
  final Period period;
  final List<int> perDay; // by day of the period, the first being 1
  final bool debit;

  @override
  Widget build(BuildContext context) {
    final totals = <DateTime, int>{}; // by the 1st of the month, in date order
    for (var x = 1; x < perDay.length; x++) {
      final d = period.day(x - 1);
      totals.update(DateTime(d.year, d.month), (s) => s + perDay[x], ifAbsent: () => perDay[x]);
    }
    return Column(
      children: [
        for (final (i, e) in totals.entries.indexed)
          Container(
            padding: const EdgeInsets.fromLTRB(8, 12, 0, 12),
            decoration: i == 0
                ? null
                : BoxDecoration(
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    DateFormat('MMMM y').format(e.key),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  e.value == 0 ? formatMinor(0) : '${debit ? '-' : '+'}${formatMinor(e.value)}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: e.value == 0 ? AppColors.muted : (debit ? AppColors.text : AppColors.income),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A pair of bars per wallet, what went out of it and what came in, then a row per wallet with the two figures.
class _Accounts extends StatelessWidget {
  const _Accounts(this.wallets, this.rows);
  final List<Wallet> wallets;
  final List<TxRow> rows;

  @override
  Widget build(BuildContext context) {
    final (:out, :into) = walletSums(wallets, rows);
    final top = [...out.values, ...into.values].fold(0, max) / 100 * 1.1;
    final small = TextStyle(fontSize: 10.5, color: AppColors.muted);
    Widget key(String name, Color c) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          name,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.muted),
        ),
      ],
    );
    BarChartRodData rod(int minor, Color c) => BarChartRodData(
      toY: minor / 100,
      color: c,
      width: 10,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      decoration: cardBox(radius: 18),
      child: Column(
        children: [
          if (top > 0) ...[
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 16,
                children: [key('Expense', AppColors.expenseFill), key('Income', AppColors.incomeFill)],
              ),
            ),
            const SizedBox(height: 12),
            _chart(
              'Spending and income per wallet, as bars; each wallet is listed below',
              SizedBox(
                height: 220,
                child: BarChart(
                  BarChartData(
                    maxY: top,
                    barGroups: [
                      for (final (i, w) in wallets.indexed)
                        BarChartGroupData(
                          x: i,
                          barsSpace: 3,
                          barRods: [rod(out[w.id]!, AppColors.expenseFill), rod(into[w.id]!, AppColors.incomeFill)],
                        ),
                    ],
                    titlesData: FlTitlesData(
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 52,
                          interval: top / 3,
                          getTitlesWidget: (v, meta) => Text('Rs ${_compact(v)}', style: small),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 64,
                          getTitlesWidget: (v, meta) => Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Transform.rotate(
                              angle: -pi / 4, // slanted, as MyMoney writes them, so longer names fit
                              child: Text(
                                wallets[v.toInt()].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: small,
                              ),
                            ),
                          ),
                        ),
                      ),
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                    ),
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      horizontalInterval: top / 3,
                      getDrawingHorizontalLine: (_) =>
                          FlLine(color: AppColors.border, strokeWidth: 1, dashArray: [4, 4]),
                    ),
                    borderData: FlBorderData(show: false),
                    barTouchData: BarTouchData(enabled: false),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          for (final (i, w) in wallets.indexed) _WalletRow(w, out[w.id]!, into[w.id]!, line: i > 0 || top > 0),
        ],
      ),
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow(this.wallet, this.out, this.into, {required this.line});
  final Wallet wallet;
  final int out;
  final int into;
  final bool line; // a hairline over it, between it and what is above

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 12),
    decoration: line
        ? BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.border)),
          )
        : null,
    child: Row(
      children: [
        WalletIcon(wallet),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                wallet.name,
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.text),
              ),
              const SizedBox(height: 4),
              SpentReceived(out, into),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Spending against income in each of the six months up to the one shown, newest first.
class _Months extends StatelessWidget {
  const _Months(this.series);
  final List<({DateTime month, int expense, int income})> series;

  @override
  Widget build(BuildContext context) {
    final top = series.fold(0, (m, s) => max(m, max(s.expense, s.income))); // fills a bar
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: cardBox(radius: 18),
      child: Column(children: [for (final m in series.reversed) _MonthRow(m.month, m.expense, m.income, top)]),
    );
  }
}

/// A month's name, then two bars: what went out and what came in, against the biggest figure of the six.
class _MonthRow extends StatelessWidget {
  const _MonthRow(this.month, this.expense, this.income, this.top);
  final DateTime month;
  final int expense;
  final int income;
  final int top;

  Widget _bar(String sign, int minor, Color fill, Color text) => Row(
    children: [
      Expanded(
        child: LinearProgressIndicator(
          value: top == 0 ? 0 : minor / top,
          minHeight: 6,
          borderRadius: BorderRadius.circular(6),
          color: fill,
          backgroundColor: AppColors.tint,
        ),
      ),
      SizedBox(
        width: 112,
        child: Text(
          '$sign${formatMinor(minor)}',
          textAlign: TextAlign.end,
          style: TextStyle(color: text, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        SizedBox(
          width: 44,
          child: Text(
            DateFormat.MMM().format(month),
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text),
          ),
        ),
        Expanded(
          child: Column(
            children: [
              _bar('-', expense, AppColors.expenseFill, AppColors.expense),
              const SizedBox(height: 6),
              _bar('+', income, AppColors.incomeFill, AppColors.income),
            ],
          ),
        ),
      ],
    ),
  );
}
