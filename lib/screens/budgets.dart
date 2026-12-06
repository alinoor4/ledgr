import 'package:flutter/material.dart';

import '../db.dart';
import '../money.dart';
import '../widgets.dart';

/// The monthly limits. Setting them, and the progress bars, come with M3.
class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context) => Live(
    () => db.watchBudgets(),
    (context, list) => list.isEmpty
        ? pullable(const EmptyState(Icons.savings_outlined, 'No budgets yet.'))
        : ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              for (final b in list)
                ListTile(
                  leading: CategoryDisc(b.category),
                  title: Text(b.category.name),
                  trailing: Text(formatMinor(b.limit)),
                ),
            ],
          ),
  );
}
