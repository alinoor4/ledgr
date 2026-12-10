import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../period.dart';
import '../theme/app_colors.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';

/// MyMoney's Analysis: the period's figures under the period bar (a week, a month, 3 or 6 months, a year), then the
/// chart picked from the menu. Every chart is worked out from the period's rows; Transfers are left out of every
/// figure. The charts' doubles are for drawing only.
class AnalysisScreen extends StatefulWidget {
  const AnalysisScreen({super.key});

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

enum _View {
  expenseOverview('Expense overview'),
  incomeOverview('Income overview'),
  expenseFlow('Expense flow'),
  incomeFlow('Income flow'),
  accounts('Account analysis'),
  months('Last 6 months'); // LEDGR's own: month by month, up to the period's last month

  const _View(this.label);
  final String label;
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  // shortcut: the period is this tab's own; MyMoney may share one across its tabs (its funnel dialog isn't in the
  // screenshots yet), so look at that before giving Records and Budgets the same bar.
  var _period = Period.of(PeriodKind.month, DateTime.now());
  var _view = _View.expenseOverview;

  @override
  Widget build(BuildContext context) {
    final last = _period.lastDay;
    return Column(
      children: [
        PeriodHeader(_period, (p) => setState(() => _period = p)),
        Expanded(
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(), // so a short page can still be pulled to sync
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Center(
                child: PopupMenuButton<_View>(
                  tooltip: 'Choose a chart',
                  initialValue: _view,
                  onSelected: (v) => setState(() => _view = v),
                  itemBuilder: (context) => [
                    for (final v in _View.values) PopupMenuItem(value: v, child: Text(v.label)),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.accent),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.expand_more),
                        const SizedBox(width: 8),
                        Flexible(
                          // wraps, not overflows, when the phone's text size is large
                          child: Text(
                            _view.label.toUpperCase(),
                            semanticsLabel: 'Chart: ${_view.label}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_view == _View.months)
                Live(
                  key: ValueKey(('months', _period)),
                  () => db.watchMonthly(DateTime(last.year, last.month), 6),
                  (context, s) => _Months(s),
                )
              else
                Live(key: ValueKey(('rows', _period)), () => db.watchTx(from: _period.start, to: _period.end), (
                  context,
                  all,
                ) {
                  final rows = [
                    for (final r in all)
                      if (!r.category.excludeFromTotals) r,
                  ];
                  List<TxRow> only(String d) => [
                    for (final r in rows)
                      if (r.tx.direction == d) r,
                  ];
                  return switch (_view) {
                    _View.expenseOverview => _Overview(only('debit'), debit: true, when: _period.phrase),
                    _View.incomeOverview => _Overview(only('credit'), debit: false, when: _period.phrase),
                    _View.expenseFlow => _Flow(_period, only('debit'), debit: true),
                    _View.incomeFlow => _Flow(_period, only('credit'), debit: false),
                    _ => Live(() => db.select(db.wallets).watch(), (context, wallets) => _Accounts(wallets, rows)),
                  };
                }),
            ],
          ),
        ),
      ],
    );
  }
}

Color _colour(Category c) => (categoryStyles[c.icon] ?? categoryStyles['category']!).color;

/// Rupees for an axis or a calendar day: "550", "9.7K". Without decimals, "40" and not "40.5".
String _compact(num rupees) =>
    NumberFormat.compact().format(showDecimals || rupees.abs() >= 1000 ? rupees : rupees.round());

/// A chart a screen reader skips with one line: the same figures are listed under it.
Widget _chart(String label, Widget chart) => Semantics(
  label: label,
  child: ExcludeSemantics(child: chart),
);

/// A donut of [rows] by category with its legend, then a row per category with its total, a bar and its share. Tapping
/// a slice names it in the middle with its share (tap it again, or the empty middle, to clear).
class _Overview extends StatefulWidget {
  const _Overview(this.rows, {required this.debit, required this.when});
  final List<TxRow> rows; // one direction's
  final bool debit;
  final String when; // the period, as a sentence needs it: "December"

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  int? _touched; // a slice's place in the list below; the list can change under it, so it is checked when used

  @override
  Widget build(BuildContext context) {
    final debit = widget.debit;
    final byCategory = <Category, int>{};
    for (final r in widget.rows) {
      byCategory.update(r.category, (s) => s + r.tx.amountMinor, ifAbsent: () => r.tx.amountMinor);
    }
    final sorted = byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final total = widget.rows.fold(0, (s, r) => s + r.tx.amountMinor);
    if (total == 0) {
      return EmptyState(Icons.donut_large, debit ? 'No spending in ${widget.when}.' : 'No income in ${widget.when}.');
    }
    final picked = _touched != null && _touched! < sorted.length ? sorted[_touched!] : null;
    return Column(
      children: [
        _chart(
          '${debit ? 'Spending' : 'Income'} by category, as a donut; each category is listed below',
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
                        sectionsSpace: 0,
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
                    if (picked == null)
                      Text(debit ? 'Expenses' : 'Income')
                    else
                      SizedBox(
                        width: 90,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(picked.key.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            Text(
                              '${(100 * picked.value / total).toStringAsFixed(2)}%',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in sorted)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Container(width: 14, height: 14, color: _colour(e.key)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(e.key.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        for (final e in sorted) _ShareRow(e.key, e.value, total, debit: debit),
      ],
    );
  }
}

class _ShareRow extends StatelessWidget {
  const _ShareRow(this.category, this.amount, this.total, {required this.debit});
  final Category category;
  final int amount;
  final int total;
  final bool debit;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      children: [
        CategoryDisc(category),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(category.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Text(
                    '${debit ? '-' : '+'}${formatMinor(amount)}',
                    style: TextStyle(color: debit ? AppColors.expense : AppColors.income),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: amount / total,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                color: _colour(category),
                backgroundColor: AppColors.card,
              ),
            ],
          ),
        ),
        SizedBox(width: 64, child: Text('${(100 * amount / total).toStringAsFixed(2)}%', textAlign: TextAlign.end)),
      ],
    ),
  );
}

/// Each day's total of [rows] as a line over [period], then what the days came to: a calendar for a week or a month, a
/// total for each month for anything longer.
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
    final colour = debit ? AppColors.expense : AppColors.income;
    if (top == 0) {
      return EmptyState(Icons.show_chart, '${debit ? 'No spending' : 'No income'} in ${period.phrase}.');
    }
    final small = TextStyle(fontSize: 11, color: AppColors.muted);
    final axisDay = days > 31 ? DateFormat.MMM() : DateFormat('MMM d'); // months only, when days would crowd
    return Column(
      children: [
        _chart(
          '${debit ? 'Spending' : 'Income'} per day, as a line; each day is in the calendar below',
          SizedBox(
            height: 220,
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
                    barWidth: 2,
                    dotData: FlDotData(
                      show: days <= 35, // a dot a day would hide a longer line
                      getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                        radius: 3,
                        color: AppColors.background, // hollow, as MyMoney draws them
                        strokeWidth: 1.5,
                        strokeColor: colour,
                      ),
                    ),
                    belowBarData: BarAreaData(show: true, color: colour.withValues(alpha: 0.15)),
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
                  getDrawingHorizontalLine: (_) => FlLine(color: AppColors.border, strokeWidth: 1),
                ),
                borderData: FlBorderData(show: false),
                // A tap on the line names the day and its total, as MyMoney's tooltip does.
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => AppColors.card,
                    getTooltipItems: (spots) => [
                      for (final s in spots)
                        LineTooltipItem(
                          '${DateFormat('MMM d').format(period.day(s.x.toInt() - 1))}\n'
                          '${formatMinor(perDay[s.x.toInt()])}',
                          TextStyle(color: colour, fontWeight: FontWeight.w600),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        if (period.kind == PeriodKind.week || period.kind == PeriodKind.month)
          _Calendar(period, perDay, debit: debit)
        else
          _MonthTotals(period, perDay, debit: debit),
      ],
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
    if (x == null) return const SizedBox(height: 52);
    final minor = perDay[x];
    final date = period.day(x - 1);
    final label = DateFormat.MMMd().format(date);
    return Semantics(
      label: minor == 0 ? label : '$label, ${debit ? 'spent' : 'received'} ${formatMinor(minor)}',
      excludeSemantics: true,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${date.day}', style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const Spacer(),
              if (minor > 0)
                Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    child: Text(
                      '${debit ? '-' : '+'}${_compact(minor / 100)}',
                      style: TextStyle(fontSize: 12, color: debit ? AppColors.expense : AppColors.income),
                    ),
                  ),
                ),
            ],
          ),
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
    final line = BorderSide(color: AppColors.border);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(period.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Table(
          border: TableBorder(horizontalInside: line, verticalInside: line, bottom: line),
          children: [
            TableRow(
              decoration: BoxDecoration(border: Border(bottom: line)),
              children: [
                for (final d in const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Center(child: Text(d)),
                  ),
              ],
            ),
            for (var w = 0; w < cells.length; w += 7)
              TableRow(children: [for (final d in cells.sublist(w, w + 7)) _day(d)]),
          ],
        ),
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(period.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        for (final e in totals.entries)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  // shrinks, not overflows, when the phone's text size is large
                  child: Text(DateFormat('MMMM, y').format(e.key), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 12),
                e.value == 0
                    ? Text(formatMinor(0), style: mutedStyle)
                    : Text(
                        '${debit ? '-' : '+'}${formatMinor(e.value)}',
                        style: TextStyle(color: debit ? AppColors.expense : AppColors.income),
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
    final small = TextStyle(fontSize: 11, color: AppColors.muted);
    Widget key(String name, Color c) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 12, height: 12, color: c),
        const SizedBox(width: 6),
        Text(name),
      ],
    );
    return Column(
      children: [
        if (top > 0) ...[
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(spacing: 16, children: [key('Expense', AppColors.expense), key('Income', AppColors.income)]),
          ),
          const SizedBox(height: 8),
          _chart(
            'Spending and income per wallet, as bars; each wallet is listed below',
            SizedBox(
              height: 260,
              child: BarChart(
                BarChartData(
                  maxY: top,
                  barGroups: [
                    for (final (i, w) in wallets.indexed)
                      BarChartGroupData(
                        x: i,
                        barsSpace: 2,
                        barRods: [
                          BarChartRodData(
                            toY: out[w.id]! / 100,
                            color: AppColors.expense,
                            width: 8,
                            borderRadius: BorderRadius.zero,
                          ),
                          BarChartRodData(
                            toY: into[w.id]! / 100,
                            color: AppColors.income,
                            width: 8,
                            borderRadius: BorderRadius.zero,
                          ),
                        ],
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
                    getDrawingHorizontalLine: (_) => FlLine(color: AppColors.border, strokeWidth: 1),
                  ),
                  borderData: FlBorderData(show: false),
                  barTouchData: BarTouchData(enabled: false),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        for (final w in wallets) _WalletRow(w, out[w.id]!, into[w.id]!),
      ],
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow(this.wallet, this.out, this.into);
  final Wallet wallet;
  final int out;
  final int into;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      children: [
        WalletIcon(wallet),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(wallet.name), const SizedBox(height: 4), SpentReceived(out, into)],
          ),
        ),
      ],
    ),
  );
}

/// Spending against income for each of the six months up to the one shown, newest first.
class _Months extends StatelessWidget {
  const _Months(this.series);
  final List<({DateTime month, int expense, int income})> series;

  @override
  Widget build(BuildContext context) {
    final top = series.fold(0, (m, s) => max(m, max(s.expense, s.income))); // fills a bar
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text('Spent and income in each month, newest first.', style: mutedStyle),
        ),
        for (final m in series.reversed) _MonthRow(m.month, m.expense, m.income, top),
      ],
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

  Widget _bar(String sign, int minor, Color color) => Row(
    children: [
      Expanded(
        child: LinearProgressIndicator(
          value: top == 0 ? 0 : minor / top,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          color: color,
          backgroundColor: AppColors.card,
        ),
      ),
      SizedBox(
        width: 112,
        child: Text(
          '$sign${formatMinor(minor)}',
          textAlign: TextAlign.end,
          style: TextStyle(color: color, fontSize: 13),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        SizedBox(width: 44, child: Text(DateFormat.MMM().format(month))),
        Expanded(
          child: Column(
            children: [
              _bar('-', expense, AppColors.expense),
              const SizedBox(height: 4),
              _bar('+', income, AppColors.income),
            ],
          ),
        ),
      ],
    ),
  );
}
