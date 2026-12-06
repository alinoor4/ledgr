// The M3 screens drawn from an in-memory ledger at a phone's width, to catch a layout error or a
// wrong colour here before a phone does. (The fonts differ from the phone's, so sizes are not exact.)
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/screens/analysis.dart';
import 'package:ledgr/screens/budgets.dart';
import 'package:ledgr/screens/categories.dart';
import 'package:ledgr/theme/app_colors.dart';
import 'package:ledgr/theme/app_theme.dart';

void main() {
  late AppDatabase d;
  late Map<String, int> cat; // category name → id

  Future<void> spend(String category, int minor, {DateTime? at}) => d
      .into(d.transactions)
      .insert(
        TransactionsCompanion.insert(
          walletId: 1,
          direction: 'debit',
          amountMinor: minor,
          categoryId: cat[category]!,
          occurredAt: at ?? DateTime.now(),
          source: 'manual',
        ),
      );

  /// Lets streams, queries and short animations finish: real time passes, then a frame is drawn. A few
  /// rounds, because a screen can start a second query once the first has drawn.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// Seeds a ledger and draws [screen] on a 360 dp wide phone, tall so that a list builds every row.
  Future<void> show(WidgetTester tester, Widget screen, Future<void> Function() seed) async {
    tester.view.physicalSize = const Size(1080, 4800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      d = AppDatabase(NativeDatabase.memory());
      db = d;
      cat = {for (final c in await d.select(d.categories).get()) c.name: c.id};
      await seed();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: screen),
      ),
    );
    await settle(tester);
  }

  /// Takes the screen down and closes the ledger, so no stream is left running.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
  }

  testWidgets('a budget card is amber from 80% of its limit and coral over it', (tester) async {
    await show(tester, const BudgetsScreen(), () async {
      await spend('Food', 85000);
      await spend('Bills', 120000);
      await d.setBudget(cat['Food']!, 100000);
      await d.setBudget(cat['Bills']!, 100000);
    });

    final bars = tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect([for (final b in bars) b.color], [AppColors.warning, AppColors.expense]);
    expect(find.text('Limit exceeded'), findsOneWidget);
    expect(find.text('Rs 2,000.00'), findsOneWidget); // total budget
    expect(find.text('Rs 2,050.00'), findsOneWidget); // spent in the budgeted categories
    expect(find.text('SET BUDGET'), findsNWidgets(4)); // Transport, Shopping, Mobile, Other
    await finish(tester);
  });

  testWidgets('SET BUDGET refuses a zero and saves the amount typed', (tester) async {
    await show(tester, const BudgetsScreen(), () async {});

    await tester.tap(find.text('SET BUDGET').first); // Food
    await settle(tester);
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('SET'));
    await tester.pump();
    expect(find.text('The amount must be more than zero'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '1250.5');
    await tester.tap(find.text('SET'));
    await settle(tester);
    final saved = await tester.runAsync(() => d.select(d.budgets).get());
    expect([for (final b in saved!) (b.categoryId, b.monthlyLimitMinor)], [(cat['Food'], 125050)]);
    expect(find.text('Limit exceeded'), findsNothing);
    expect(find.text('Rs 1,250.50'), findsWidgets); // its card and the total
    await finish(tester);
  });

  testWidgets('the category dialog refuses a name in use, then saves the new name and icon', (tester) async {
    await show(tester, const CategoriesScreen(), () async => d.addCategory('Rent', 'home'));

    await tester.tap(find.byType(PopupMenuButton<String>));
    await settle(tester);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(find.text('Edit category'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'food'); // Food exists, and case does not matter
    await tester.tap(find.text('SAVE'));
    await settle(tester);
    expect(find.text('"food" is already a category'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Housing');
    await tester.tap(find.byTooltip('school'));
    await tester.pump();
    await tester.tap(find.text('SAVE'));
    await settle(tester);
    expect(find.text('Edit category'), findsNothing);
    final rows = await tester.runAsync(() => d.select(d.categories).get());
    expect(
      [
        for (final c in rows!)
          if (c.name == 'Housing') c.icon,
      ],
      ['school'],
    );
    expect(rows.any((c) => c.name == 'Rent'), isFalse);
    await finish(tester);
  });

  testWidgets('only the user\'s own categories have a menu, and learned merchants are listed', (tester) async {
    await show(tester, const CategoriesScreen(), () async {
      await d.addCategory('Rent', 'home');
      await d
          .into(d.merchantCategories)
          .insert(MerchantCategoriesCompanion.insert(merchant: 'careem', categoryId: cat['Transport']!));
    });

    expect(find.text('Built in'), findsNWidgets(8));
    expect(find.text('Rent'), findsOneWidget);
    expect(find.byType(PopupMenuButton<String>), findsOneWidget);
    expect(find.text('careem'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('analysis shows the month by category and the six months up to it', (tester) async {
    await show(tester, const AnalysisScreen(), () async {
      await spend('Food', 100000);
      await spend('Bills', 50000, at: DateTime(DateTime.now().year, DateTime.now().month - 1, 15));
    });

    expect(find.text('Food'), findsOneWidget); // this month's spending, as a bar
    expect(find.text('Bills'), findsNothing); // last month's is in the six months, not in this one
    final now = DateTime.now();
    for (var i = 0; i < 6; i++) {
      expect(find.text(DateFormat.MMM().format(DateTime(now.year, now.month - i))), findsOneWidget);
    }
    await finish(tester);
  });
}
