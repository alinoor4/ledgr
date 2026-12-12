import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../db.dart';
import '../money.dart';
import '../theme/app_colors.dart';
import '../widgets.dart';

/// A limit per expense category for each month (as MyMoney keeps them): the month bar picks the month whose limits and
/// spending are shown, and a month starts with no limits. Over the cards, a gauge of the month's limits together; a card
/// turns amber at 80% of its limit and coral at 100%, and a tap on it changes or removes the limit.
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
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(), // so a short list can still be pulled to sync
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        MonthBar(_month, (m) => setState(() => _month = m)),
        Live(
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Only what went out of the budgeted categories, so it sits against their limits.
                if (budgeted.isNotEmpty)
                  _Summary(_month, budgeted.fold(0, (s, r) => s + r.limit!), budgeted.fold(0, (s, r) => s + r.spent)),
                const SectionTitle('Category budgets'),
                if (budgeted.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('No budgets this month yet. Set one below.', style: mutedStyle),
                  ),
                for (final r in budgeted) _BudgetCard(r.category, r.limit!, r.spent, _month),
                if (unbudgeted.isNotEmpty) ...[
                  const SectionTitle('Not budgeted'),
                  groupCard([for (final r in unbudgeted) _UnbudgetedRow(r.category, r.spent, _month)]),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

/// The month's limits together: a gauge of the share spent, what is left of them, and what that comes to a day.
class _Summary extends StatelessWidget {
  const _Summary(this.month, this.limit, this.spent);
  final DateTime month;
  final int limit;
  final int spent;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final share = limit == 0 ? 1.0 : spent / limit;
    final over = spent > limit;
    final (:allowed, :average) = perDay(month, now, limit: limit, spent: spent);
    Widget figure(String label, int minor) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: mutedStyle),
        const SizedBox(height: 2),
        Text(
          '${formatMinor(minor)}/day',
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.text),
        ),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(18),
      decoration: cardBox(),
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(
                width: 116,
                height: 66,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        // a full ring in one colour: a gradient's end would show its first colour under the round cap
                        painter: _Gauge(
                          share,
                          AppColors.tint,
                          share >= 1 ? const [AppColors.expenseFill, AppColors.expenseFill] : AppColors.progress,
                        ),
                      ),
                    ),
                    Text(
                      '${(share * 100).round()}%',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: over ? AppColors.expense : AppColors.text,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(over ? 'Over budget by' : 'Remaining', style: mutedStyle),
                    FittedBox(
                      fit: BoxFit.scaleDown, // a big sum shrinks, not overflows
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formatMinor((limit - spent).abs()),
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: over ? AppColors.expense : AppColors.text,
                        ),
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text('of ${formatMinor(limit)} budget', style: mutedStyle),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      daysLeftLabel(month, now),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.accent),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (allowed != null || average != null) ...[
            Divider(height: 28, color: AppColors.border),
            Row(
              children: [
                if (allowed != null) Expanded(child: figure('Daily limit', allowed)),
                if (average != null) Expanded(child: figure('Avg spending', average)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A half ring from the left over to the right, filled along it to [share] (no further than full). Drawing only: the
/// figures beside it say the same in words.
class _Gauge extends CustomPainter {
  _Gauge(this.share, this.track, this.colours);
  final double share;
  final Color track;
  final List<Color> colours;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 12.0;
    final ring = Rect.fromCircle(
      center: Offset(size.width / 2, size.height - stroke / 2),
      radius: min(size.width / 2, size.height) - stroke / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(ring, pi, pi, false, paint);
    if (share <= 0) return;
    paint.shader = SweepGradient(startAngle: pi, endAngle: 2 * pi, colors: colours).createShader(ring);
    canvas.drawArc(ring, pi, pi * min(share, 1.0), false, paint);
  }

  @override
  bool shouldRepaint(_Gauge old) => old.share != share || old.track != track || old.colours != colours;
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
    final (fill, tone) = spent >= limit
        ? (AppColors.expenseFill, AppColors.expense)
        : spent * 5 >= limit * 4
        ? (AppColors.warningFill, AppColors.warning)
        : (AppColors.incomeFill, AppColors.income);
    final share = limit == 0 ? 1.0 : spent / limit;
    final over = spent > limit;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: cardBox(radius: 18),
      child: Material(
        type: MaterialType.transparency, // for the ripple, over the card's colour
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => _askLimit(context, category, month, limit),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CategoryDisc(category, size: 44),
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
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            over ? '${formatMinor(spent - limit)} over' : '${formatMinor(limit - spent)} left',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: over ? AppColors.expense : AppColors.text,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: min(share, 1.0),
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(8),
                        color: fill,
                        backgroundColor: AppColors.tint,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown, // long sums shrink a little rather than wrap
                              alignment: Alignment.centerLeft,
                              child: Text('${formatMinor(spent)} of ${formatMinor(limit)}', style: mutedStyle),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(100 * share).toStringAsFixed(1)}%',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: tone),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    child: Row(
      children: [
        CategoryDisc(category),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                category.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text),
              ),
              if (spent > 0) Text('Spent ${formatMinor(spent)}', style: mutedStyle),
            ],
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: () => _askLimit(context, category, month, null),
          style: TextButton.styleFrom(
            backgroundColor: AppColors.accentSoft,
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 14),
          ),
          child: const Text('Set budget'),
        ),
      ],
    ),
  );
}

/// Asks for [category]'s limit for [month], prefilled with [current] when there is one, and saves it, or, for a limit
/// that is set, removes it.
Future<void> _askLimit(BuildContext context, Category category, DateTime month, int? current) async {
  final minor = await showDialog<int>(context: context, builder: (_) => _LimitDialog(category, month, current));
  if (minor == 0) {
    await db.clearBudget(category.id, month);
  } else if (minor != null) {
    await db.setBudget(category.id, month, minor);
  }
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
          Text('Month: ${DateFormat('MMMM yyyy').format(widget.month)}', style: mutedStyle),
        ],
      ),
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, 0), // 0: remove it (a limit of 0 can't be typed)
          style: TextButton.styleFrom(foregroundColor: AppColors.expense),
          child: const Text('Remove'),
        ),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(
        onPressed: () {
          if (_form.currentState!.validate()) Navigator.pop(context, parseMinor(_limit.text));
        },
        child: const Text('Save'),
      ),
    ],
  );
}
