import 'package:flutter/material.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../theme/category_icons.dart';
import '../widgets.dart';

/// This month's spending by category (the plan's M3 adds the month picker and the 6-month view).
class AnalyticsScreen extends StatelessWidget {
  const AnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context) => Live(
    () {
      final (from, to) = monthRange(DateTime.now());
      return db.watchSpend(from, to);
    },
    (context, spend) {
      if (spend.isEmpty) return pullable(const EmptyState(Icons.bar_chart, 'No spending this month yet.'));
      final total = spend.fold(0, (sum, s) => sum + s.total);
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
        padding: const EdgeInsets.all(16),
        children: [
          const Text('SPENT THIS MONTH', style: mutedStyle),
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
  );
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
