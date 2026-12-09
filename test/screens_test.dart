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
import 'package:ledgr/screens/edit.dart';
import 'package:ledgr/screens/records.dart';
import 'package:ledgr/sync.dart';
import 'package:ledgr/theme/app_colors.dart';
import 'package:ledgr/theme/app_theme.dart';
import 'package:ledgr/widgets.dart';

void main() {
  late AppDatabase d;
  late Map<String, int> cat; // category name → id

  Future<void> spend(String category, int minor, {DateTime? at, bool credit = false}) => d
      .into(d.transactions)
      .insert(
        TransactionsCompanion.insert(
          walletId: 1,
          direction: credit ? 'credit' : 'debit',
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

  group('analysis', () {
    final now = DateTime.now();

    /// Opens the chart menu and picks [label].
    Future<void> pick(WidgetTester tester, String label) async {
      await tester.tap(find.byTooltip('Choose a chart'));
      await settle(tester);
      await tester.tap(find.text(label).last);
      await settle(tester);
    }

    testWidgets('the overviews show this month by category, without Transfers', (tester) async {
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000);
        await spend('Bills', 25000);
        await spend('Transfers', 90000);
        await spend('Shopping', 50000, at: DateTime(now.year, now.month - 1, 15)); // last month
        await spend('Income', 200000, credit: true);
      });
      expect(find.text('EXPENSE OVERVIEW'), findsOneWidget);
      expect(find.text('Food'), findsNWidgets(2)); // in the donut's legend and in its row
      expect(find.text('75.00%'), findsOneWidget);
      expect(find.text('25.00%'), findsOneWidget);
      expect(find.text('Transfers'), findsNothing);
      expect(find.text('Shopping'), findsNothing);

      await pick(tester, 'Income overview');
      expect(find.text('+Rs 2,000.00'), findsOneWidget);
      expect(find.text('100.00%'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('the flow adds up each day on the calendar', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000, at: DateTime(now.year, now.month, 1, 10));
        await spend('Bills', 1200000, at: DateTime(now.year, now.month, 1, 12));
      });
      await pick(tester, 'Expense flow');
      expect(find.text('-12.8K'), findsOneWidget); // Rs 12,750 on the 1st
      for (final day in [1, 7, 14, 21, 28]) {
        expect(find.text('${DateFormat.MMM().format(now)} $day'), findsOneWidget, reason: 'axis label for day $day');
      }
      expect(find.bySemanticsLabel(RegExp(r', spent Rs 12,750\.00$')), findsOneWidget);
      semantics.dispose();
      await finish(tester);
    });

    testWidgets('account analysis gives every wallet what went out and what came in', (tester) async {
      await show(tester, const AnalysisScreen(), () async {
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
        await spend('Food', 75000);
        await spend('Income', 200000, credit: true);
      });
      await pick(tester, 'Account analysis');
      expect(find.text('-Rs 750.00'), findsOneWidget); // Cash
      expect(find.text('+Rs 2,000.00'), findsOneWidget);
      expect(find.text('-Rs 0.00'), findsOneWidget); // NayaPay
      expect(find.text('+Rs 0.00'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Last 6 months shows the six months up to the one shown', (tester) async {
      await show(tester, const AnalysisScreen(), () async => spend('Food', 100000));
      await pick(tester, 'Last 6 months');
      for (var i = 0; i < 6; i++) {
        expect(find.text(DateFormat.MMM().format(DateTime(now.year, now.month - i))), findsOneWidget);
      }
      await finish(tester);
    });
  });

  group('the add form', () {
    /// Opens [screen] from a button, as the app does, so SAVE has somewhere to go back to.
    Widget opener(Widget Function() screen) => Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen())),
        child: const Text('OPEN'),
      ),
    );

    List<bool> enabled(WidgetTester tester) => [
      for (final s in tester.widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>)).segments) s.enabled,
    ];

    testWidgets('the keypad works a sum out, and a transfer needs both wallets', (tester) async {
      await show(tester, opener(() => const EditScreen()), () async {
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
      });
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      for (final k in ['4', '5', '0', '+', '−', '5', '0']) {
        await tester.tap(find.text(k));
        await tester.pump();
      }
      expect(find.text('450−50'), findsOneWidget); // the second operator replaced the first
      await tester.tap(find.text('='));
      await tester.pump();
      expect(find.text('400'), findsOneWidget);

      await tester.tap(find.text('TRANSFER'));
      await tester.pump();
      await tester.tap(find.text('SAVE'));
      await settle(tester);
      expect(find.text('Pick the two wallets the money moved between'), findsOneWidget);
      await tester.tap(find.text('To').last); // the button under its label
      await settle(tester);
      await tester.tap(find.text('NayaPay'));
      await settle(tester);
      await tester.tap(find.text('SAVE'));
      await settle(tester);

      expect(find.text('OPEN'), findsOneWidget);
      final rows = (await tester.runAsync(() => d.watchTx().first))!;
      expect(rows.map((r) => (r.wallet.name, r.tx.direction, r.category.name, r.tx.amountMinor)), [
        ('NayaPay', 'credit', 'Transfers', 40000),
        ('Cash', 'debit', 'Transfers', 40000),
      ]);
      await finish(tester);
    });

    testWidgets('Records shows a transfer as one transaction, from the wallet it left to the one it reached', (
      tester,
    ) async {
      await show(tester, const RecordsScreen(), () async {
        final bank = await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
        await saveTransfer(d, fromId: bank, toId: 1, minor: 50000, at: DateTime.now());
      });
      expect(find.byType(TransactionTile), findsOneWidget);
      expect(find.text('NayaPay → Cash'), findsOneWidget);
      expect(find.text('Rs 500.00'), findsOneWidget); // unsigned: money moved, not spent
      await finish(tester);
    });

    testWidgets('a review item can\'t be a transfer until it is saved', (tester) async {
      await show(tester, const EditScreen(draft: Draft(amountMinor: 50000, sourceRef: 'r1')), () async {});
      expect(enabled(tester), [true, true, false]); // INCOME, EXPENSE, TRANSFER
      await finish(tester);
    });

    testWidgets('a transfer opened on its credit stays a transfer, from the debit\'s wallet', (tester) async {
      late TxRow credit;
      await show(tester, opener(() => EditScreen(row: credit)), () async {
        await saveTransfer(
          d,
          fromId: 1,
          toId: await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay')),
          minor: 50000,
          at: DateTime.now(),
        );
        credit = (await d.watchTx().first).firstWhere((r) => r.tx.direction == 'credit');
      });
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      expect(enabled(tester), [false, false, true]);
      expect(tester.getCenter(find.text('Cash')).dx, lessThan(tester.getCenter(find.text('NayaPay')).dx)); // From, To
      expect(find.text('500'), findsOneWidget);
      await finish(tester);
    });
  });
}
