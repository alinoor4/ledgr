import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';

/// One month's spending by category as bars, then spending against income for the six months up to it.
/// Transfers are left out of every figure.
class AnalysisScreen extends StatefulWidget {
  const AnalysisScreen({super.key});

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  DateTime _month = monthRange(DateTime.now()).$1;

  @override
  Widget build(BuildContext context) {
    final (from, to) = monthRange(_month);
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: AppColors.appBar,
          child: MonthBar(_month, (m) => setState(() => _month = m)),
        ),
        Expanded(
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
            padding: const EdgeInsets.all(16),
            children: [
              Live(
                key: ValueKey(_month), // Live opens its stream once, so a new month needs a new Live
                () => db.watchSpend(from, to),
                (context, spend) {
                  if (spend.isEmpty) {
                    return EmptyState(Icons.bar_chart, 'No spending in ${DateFormat.MMMM().format(_month)}.');
                  }
                  final total = spend.fold(0, (sum, s) => sum + s.total);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('SPENT', style: mutedStyle),
                      const SizedBox(height: 4),
                      Text(
                        formatMinor(total),
                        style: const TextStyle(color: AppColors.expense, fontSize: 28, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 16),
                      for (final s in spend) _SpendRow(s.category, s.total, total),
                    ],
                  );
                },
              ),
              const SectionTitle('Last 6 months'),
              Live(key: ValueKey(_month), () => db.watchMonthly(_month, 6), (context, series) {
                final top = series.fold(0, (m, s) => max(m, max(s.expense, s.income))); // fills a bar
                return Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Spent and income in each month, newest first.', style: mutedStyle),
                      ),
                    ),
                    for (final m in series.reversed) _MonthRow(m.month, m.expense, m.income, top),
                  ],
                );
              }),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpendRow extends StatelessWidget {
  const _SpendRow(this.category, this.amount, this.total);
  final Category category;
  final int amount;
  final int total;

  @override
  Widget build(BuildContext context) => Padding(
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(category.name),
                  Text(formatMinor(amount), style: const TextStyle(color: AppColors.expense)),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: amount / total,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                color: (categoryStyles[category.icon] ?? categoryStyles['category']!).color,
                backgroundColor: AppColors.card,
              ),
            ],
          ),
        ),
        SizedBox(
          width: 48,
          child: Text('${(100 * amount / total).round()}%', textAlign: TextAlign.end, style: mutedStyle),
        ),
      ],
    ),
  );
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
