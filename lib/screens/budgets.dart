import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../widgets.dart';

/// A limit per expense category for each month (as MyMoney keeps them): the month bar picks the month whose limits and
/// spending are shown, and a month starts with no limits. A card goes amber at 80% of its limit and coral at 100%.
class BudgetsScreen extends StatefulWidget {
  const BudgetsScreen({super.key});

  @override
  State<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends State<BudgetsScreen> {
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
          child: Live(
            key: ValueKey(_month), // Live opens its stream once, so a new month needs a new Live
            () => db.watchBudgetRows(from, to),
            (context, rows) {
              final budgeted = [
                for (final r in rows)
                  if (r.limit != null) r,
              ];
              final unbudgeted = [
                for (final r in rows)
                  if (r.limit == null) r,
              ];
              return Column(
                children: [
                  Container(
                    width: double.infinity,
                    color: AppColors.appBar, // pinned with the month bar: only the list below scrolls
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Figure('TOTAL BUDGET', budgeted.fold(0, (s, r) => s + r.limit!), AppColors.text),
                        ),
                        // Only what went out of the budgeted categories, so it sits against the limits beside it.
                        Expanded(child: Figure('SPENT', budgeted.fold(0, (s, r) => s + r.spent), AppColors.expense)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        const SectionTitle('Budgeted categories'),
                        if (budgeted.isEmpty)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Text('No limits this month yet. Set one below.', style: mutedStyle),
                          ),
                        for (final r in budgeted) _BudgetCard(r.category, r.limit!, r.spent, _month),
                        if (unbudgeted.isNotEmpty) const SectionTitle('Not budgeted this month'),
                        for (final r in unbudgeted) _UnbudgetedRow(r.category, r.spent, _month),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard(this.category, this.limit, this.spent, this.month);
  final Category category;
  final int limit;
  final int spent;
  final DateTime month; // the month the limit is for

  @override
  Widget build(BuildContext context) {
    // Whole numbers, so 80% is exactly 80%.
    final color = spent >= limit ? AppColors.expense : (spent * 5 >= limit * 4 ? AppColors.warning : AppColors.income);
    final over = spent > limit;
    Widget line(String label, int minor, Color amount) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: mutedStyle),
          Text(formatMinor(minor), style: TextStyle(color: amount)),
        ],
      ),
    );
    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: AppColors.card,
      shape: cardShape(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CategoryDisc(category, size: 36),
                const SizedBox(width: 12),
                Expanded(child: Text(category.name, style: const TextStyle(fontSize: 16))),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz),
                  tooltip: 'More',
                  onSelected: (what) => what == 'change'
                      ? _askLimit(context, category, month, limit)
                      : db.clearBudget(category.id, month),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'change', child: Text('Change limit')),
                    PopupMenuItem(value: 'remove', child: Text('Remove budget')),
                  ],
                ),
              ],
            ),
            line('Limit', limit, AppColors.text),
            line('Spent', spent, over ? AppColors.expense : AppColors.text),
            line('Remaining', limit - spent, over ? AppColors.expense : AppColors.text),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: spent >= limit ? 1 : spent / limit,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              color: color,
              backgroundColor: AppColors.background,
            ),
            if (over)
              Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Limit exceeded', style: TextStyle(color: AppColors.expense, fontSize: 13)),
              ),
          ],
        ),
      ),
    );
  }
}

class _UnbudgetedRow extends StatelessWidget {
  const _UnbudgetedRow(this.category, this.spent, this.month);
  final Category category;
  final int spent;
  final DateTime month;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: CategoryDisc(category),
    title: Text(category.name),
    subtitle: spent > 0 ? Text('Spent ${formatMinor(spent)}', style: mutedStyle) : null,
    trailing: OutlinedButton(
      onPressed: () => _askLimit(context, category, month, null),
      child: const Text('SET BUDGET'),
    ),
  );
}

/// Asks for [category]'s limit for [month], prefilled with [current] when there is one, and saves it.
Future<void> _askLimit(BuildContext context, Category category, DateTime month, int? current) async {
  final minor = await showDialog<int>(context: context, builder: (_) => _LimitDialog(category, month, current));
  if (minor != null) await db.setBudget(category.id, month, minor);
}

class _LimitDialog extends StatefulWidget {
  const _LimitDialog(this.category, this.month, this.current);
  final Category category;
  final DateTime month;
  final int? current;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  final _form = GlobalKey<FormState>();
  late final _limit = TextEditingController(text: widget.current == null ? '' : plainMinor(widget.current!));

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        CategoryDisc(widget.category, size: 32),
        const SizedBox(width: 12),
        Expanded(child: Text(widget.category.name)),
      ],
    ),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: _limit,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
            decoration: const InputDecoration(labelText: 'Limit', prefixText: 'Rs '),
            validator: checkAmount,
          ),
          const SizedBox(height: 12),
          Text('Month: ${DateFormat('MMMM, yyyy').format(widget.month)}', style: mutedStyle),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
      TextButton(
        onPressed: () {
          if (_form.currentState!.validate()) Navigator.pop(context, parseMinor(_limit.text));
        },
        child: const Text('SET'),
      ),
    ],
  );
}
