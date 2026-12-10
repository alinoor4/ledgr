// The M3 screens drawn from an in-memory ledger at a phone's width, to catch a layout error or a
// wrong colour here before a phone does. (The fonts differ from the phone's, so sizes are not exact.)
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/period.dart';
import 'package:ledgr/screens/analysis.dart';
import 'package:ledgr/screens/budgets.dart';
import 'package:ledgr/screens/categories.dart';
import 'package:ledgr/screens/edit.dart';
import 'package:ledgr/screens/records.dart';
import 'package:ledgr/screens/wallets.dart';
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
        theme: AppTheme.theme,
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
      await d.setBudget(cat['Food']!, DateTime.now(), 100000);
      await d.setBudget(cat['Bills']!, DateTime.now(), 100000);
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

  testWidgets('a limit is for one month: the next month starts with none, and the dialog names its month', (tester) async {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    await show(tester, const BudgetsScreen(), () async {
      await spend('Food', 85000);
      await d.setBudget(cat['Food']!, now, 100000);
    });
    expect(find.text('SET BUDGET'), findsNWidgets(5)); // all but Food

    await tester.tap(find.byTooltip('Next month'));
    await settle(tester);
    expect(find.text('No limits this month yet. Set one below.'), findsOneWidget);
    expect(find.text('SET BUDGET'), findsNWidgets(6));
    await tester.tap(find.text('SET BUDGET').first); // Food
    await settle(tester);
    expect(find.text('Month: ${DateFormat('MMMM, yyyy').format(next)}'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '500');
    await tester.tap(find.text('SET'));
    await settle(tester);

    final saved = await tester.runAsync(() => d.select(d.budgets).get());
    expect({for (final b in saved!) b.month: b.monthlyLimitMinor}, {monthKey(now): 100000, monthKey(next): 50000});
    await tester.tap(find.byTooltip('Previous month'));
    await settle(tester);
    expect(find.text('Rs 1,000.00'), findsNWidgets(2)); // this month's limit, and the total budget
    await finish(tester);
  });

  testWidgets('the category dialog refuses a name in use, then saves the new name and icon', (tester) async {
    await show(tester, const CategoriesScreen(), () async => d.addCategory('Rent', 'home'));

    await tester.tap(find.byType(PopupMenuButton<String>));
    await settle(tester);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(find.text('Edit category'), findsOneWidget);
    expect(find.byType(SegmentedButton<String>), findsNothing); // a category keeps the type it was added with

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

  testWidgets('the add dialog saves the type chosen, expense unless the switch says income', (tester) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(onPressed: () => showCategoryDialog(context), child: const Text('ADD')),
      ),
      () async {},
    );
    Future<void> add(String name, {bool income = false}) async {
      await tester.tap(find.text('ADD'));
      await settle(tester);
      expect(find.text('Add category'), findsOneWidget);
      await tester.enterText(find.byType(TextField), name);
      if (income) await tester.tap(find.text('INCOME'));
      await tester.pump();
      await tester.tap(find.text('SAVE'));
      await settle(tester);
    }

    await add('Salary', income: true);
    await add('Rent');
    final rows = await tester.runAsync(() => d.select(d.categories).get());
    expect({for (final c in rows!.skip(8)) c.name: c.type}, {'Salary': 'income', 'Rent': 'expense'});
    await finish(tester);
  });

  testWidgets('Categories has an Income section, an Expense section and Transfers apart', (tester) async {
    await show(tester, const CategoriesScreen(), () async {
      await d.addCategory('Rent', 'home');
      await d.addCategory('Salary', 'work', type: 'income');
    });
    final ys = [
      for (final text in [
        'Income categories', 'Income', 'Salary',
        'Expense categories', 'Food', 'Other', 'Rent',
        'Between your wallets', 'Transfers',
        'Learned merchants',
      ])
        tester.getTopLeft(find.text(text)).dy,
    ];
    expect(ys, orderedEquals([...ys]..sort()), reason: 'in this order, top to bottom');
    expect(ys.toSet(), hasLength(ys.length));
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

    testWidgets('tapping a slice of the donut names it in the middle, and tapping it again clears it', (tester) async {
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000);
        await spend('Bills', 25000);
      });
      expect(find.text('Expenses'), findsOneWidget);
      // Food, the bigger slice, starts at the top and runs clockwise, so the point to the right of the middle is on it.
      final onFood = tester.getCenter(find.byType(PieChart)) + const Offset(68, 0);
      await tester.tapAt(onFood);
      await settle(tester);
      expect(find.text('Expenses'), findsNothing);
      expect(find.text('75.00%'), findsNWidgets(2)); // its row, and the middle
      expect(find.text('Food'), findsNWidgets(3)); // the legend, its row, and the middle

      await tester.tapAt(onFood);
      await settle(tester);
      expect(find.text('Expenses'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a tap on the flow line names the day and what went out on it', (tester) async {
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000, at: DateTime(now.year, now.month, 1, 10));
        await spend('Bills', 1200000, at: DateTime(now.year, now.month, 1, 12));
      });
      await pick(tester, 'Expense flow');
      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      final first = data.lineBarsData.single.spots.first; // the 1st
      final items = data.lineTouchData.touchTooltipData.getTooltipItems([
        LineBarSpot(data.lineBarsData.single, 0, first),
      ]);
      expect(items.single!.text, '${DateFormat.MMM().format(now)} 1\nRs 12,750.00');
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

    group('periods', () {
      /// Opens the funnel and picks a length.
      Future<void> length(WidgetTester tester, String label) async {
        await tester.tap(find.byTooltip('Period'));
        await settle(tester);
        await tester.tap(find.text(label));
        await settle(tester);
      }

      /// Ten in the morning on [day], so no clock or time zone can move it to another date.
      DateTime morning(DateTime day) => DateTime(day.year, day.month, day.day, 10);

      testWidgets('3 months adds up the three months ending with this one, and the arrows step back three', (
        tester,
      ) async {
        final three = Period.of(PeriodKind.threeMonths, now);
        await show(tester, const AnalysisScreen(), () async {
          await spend('Food', 75000);
          await spend('Bills', 25000, at: DateTime(now.year, now.month - 2, 10)); // the first of the three months
          await spend('Shopping', 50000, at: DateTime(now.year, now.month - 3, 10)); // the month before them
        });
        expect(find.text('Rs 750.00'), findsOneWidget); // EXPENSE, for the month to begin with

        await length(tester, '3 months');
        expect(find.text(three.label), findsOneWidget);
        expect(find.text('Rs 1,000.00'), findsOneWidget);
        expect(find.text('Shopping'), findsNothing);

        await tester.tap(find.byTooltip('Previous 3 months'));
        await settle(tester);
        expect(find.text(three.shift(-1).label), findsOneWidget);
        expect(find.text('Rs 500.00'), findsOneWidget); // Shopping, now inside, and nothing else
        await finish(tester);
      });

      testWidgets('a week is one calendar row from Sunday, with the days it names on the axis', (tester) async {
        final semantics = tester.ensureSemantics();
        final week = Period.of(PeriodKind.week, now);
        await show(tester, const AnalysisScreen(), () async {
          await spend('Food', 75000, at: morning(week.day(2))); // the Tuesday
          await spend('Bills', 25000, at: morning(week.shift(-1).day(2))); // the Tuesday before
        });
        await length(tester, 'Week');
        await pick(tester, 'Expense flow');
        expect(find.text(week.label), findsNWidgets(2)); // the bar, and the calendar's heading
        expect(tester.widget<Table>(find.byType(Table)).children, hasLength(2)); // Sun…Sat, then the week
        for (final x in [0, 3, 6]) {
          expect(find.text(DateFormat('MMM d').format(week.day(x))), findsOneWidget, reason: 'axis label for day $x');
        }
        expect(find.bySemanticsLabel('${DateFormat.MMMd().format(week.day(2))}, spent Rs 750.00'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r', spent Rs 250\.00$')), findsNothing); // last week's
        semantics.dispose();
        await finish(tester);
      });

      testWidgets('over 3 months the flow names each month and gives what it came to', (tester) async {
        await show(tester, const AnalysisScreen(), () async {
          await spend('Food', 75000, at: DateTime(now.year, now.month - 2, 10));
          await spend('Bills', 25000, at: DateTime(now.year, now.month, 3));
        });
        await length(tester, '3 months');
        await pick(tester, 'Expense flow');
        for (var i = 0; i < 3; i++) {
          final month = DateTime(now.year, now.month - i);
          expect(find.text(DateFormat.MMM().format(month)), findsOneWidget, reason: 'axis label for $month');
          expect(find.text(DateFormat('MMMM, y').format(month)), findsOneWidget, reason: 'the total for $month');
        }
        Finder total(int back, String amount) => find.descendant(
          of: find.widgetWithText(Row, DateFormat('MMMM, y').format(DateTime(now.year, now.month - back))),
          matching: find.text(amount),
        );
        expect(total(2, '-Rs 750.00'), findsOneWidget);
        expect(total(1, 'Rs 0.00'), findsOneWidget); // nothing that month: no sign
        expect(total(0, '-Rs 250.00'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('a year names every other month on the axis and totals all twelve', (tester) async {
        await show(tester, const AnalysisScreen(), () async => spend('Food', 75000));
        await length(tester, 'Year');
        await pick(tester, 'Expense flow');
        expect(find.text('${now.year}'), findsNWidgets(2)); // the bar, and the list's heading
        for (var m = 1; m <= 12; m++) {
          final month = DateTime(now.year, m);
          expect(find.text(DateFormat('MMMM, y').format(month)), findsOneWidget, reason: 'the total for $month');
          expect(find.text(DateFormat.MMM().format(month)), m.isOdd ? findsOneWidget : findsNothing, reason: 'axis $m');
        }
        final thisMonth = find.widgetWithText(Row, DateFormat('MMMM, y').format(now)); // where Food was spent
        expect(find.descendant(of: thisMonth, matching: find.text('-Rs 750.00')), findsOneWidget);
        await finish(tester);
      });

      testWidgets('Last 6 months ends with the last month of the period', (tester) async {
        await show(tester, const AnalysisScreen(), () async => spend('Food', 100000));
        await length(tester, 'Year');
        await pick(tester, 'Last 6 months');
        for (var m = 1; m <= 12; m++) {
          expect(
            find.text(DateFormat.MMM().format(DateTime(now.year, m))),
            m >= 7 ? findsOneWidget : findsNothing,
            reason: 'month $m',
          );
        }
        await finish(tester);
      });

      testWidgets('an empty period says so in its own words', (tester) async {
        final week = Period.of(PeriodKind.week, now);
        await show(tester, const AnalysisScreen(), () async {});
        expect(find.text('No spending in ${DateFormat.MMMM().format(now)}.'), findsOneWidget);
        await length(tester, 'Week');
        expect(find.text('No spending in ${week.label}.'), findsOneWidget);
        await pick(tester, 'Income flow');
        expect(find.text('No income in ${week.label}.'), findsOneWidget);
        await finish(tester);
      });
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

    /// The Category button is the second outlined button on the form (Account is the first, then the keypad's).
    String? chosen(WidgetTester tester) => tester
        .widget<Text>(find.descendant(of: find.byType(OutlinedButton).at(1), matching: find.byType(Text)))
        .data;

    /// Opens the category sheet, reads the names on it, and closes it again by tapping outside.
    Future<List<String?>> offered(WidgetTester tester) async {
      await tester.tap(find.byType(OutlinedButton).at(1));
      await settle(tester);
      final names = [for (final t in tester.widgetList<ListTile>(find.byType(ListTile))) (t.title! as Text).data];
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      return names;
    }

    testWidgets('the category picker offers the ones for the type, and the category follows a change of type', (
      tester,
    ) async {
      await show(tester, opener(() => const EditScreen()), () async {
        await d.addCategory('Rent', 'home');
        await d.addCategory('Salary', 'work', type: 'income');
      });
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      Future<void> type(String label) async {
        await tester.tap(find.text(label));
        await tester.pump();
      }

      expect(chosen(tester), 'Other');
      expect(await offered(tester), ['Food', 'Transport', 'Bills', 'Shopping', 'Mobile', 'Transfers', 'Other', 'Rent']);

      await type('INCOME');
      expect(chosen(tester), 'Income');
      expect(await offered(tester), ['Transfers', 'Income', 'Salary']);

      await tester.tap(find.byType(OutlinedButton).at(1)); // pick Salary
      await settle(tester);
      await tester.tap(find.text('Salary'));
      await settle(tester);
      expect(chosen(tester), 'Salary');
      await type('EXPENSE'); // an income category doesn't suit an expense
      expect(chosen(tester), 'Other');

      await tester.tap(find.byType(OutlinedButton).at(1)); // Transfers suits both, so it stays
      await settle(tester);
      await tester.tap(find.text('Transfers'));
      await settle(tester);
      await type('INCOME');
      expect(chosen(tester), 'Transfers');
      await finish(tester);
    });

    testWidgets('an old row keeps a category that doesn\'t suit it, and the picker still lists it', (tester) async {
      late TxRow row;
      await show(tester, opener(() => EditScreen(row: row)), () async {
        await spend('Other', 5000, credit: true); // money in, filed under an expense category
        row = (await d.watchTx().first).single;
      });
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      expect(chosen(tester), 'Other');
      expect(await offered(tester), ['Transfers', 'Income', 'Other']);

      await tester.tap(find.text('SAVE'));
      await settle(tester);
      final saved = (await tester.runAsync(() => d.select(d.transactions).get()))!.single;
      expect((saved.direction, saved.categoryId), ('credit', cat['Other']));
      await finish(tester);
    });
  });

  group('wallets', () {
    /// A row in [walletId], this month unless [at] says otherwise.
    Future<void> entry(int walletId, String direction, int minor, String category, {DateTime? at}) => d
        .into(d.transactions)
        .insert(
          TransactionsCompanion.insert(
            walletId: walletId,
            direction: direction,
            amountMinor: minor,
            categoryId: cat[category]!,
            occurredAt: at ?? DateTime.now(),
            source: 'manual',
          ),
        );

    Future<void> openMenu(WidgetTester tester, int card) async {
      await tester.tap(find.byType(PopupMenuButton<String>).at(card));
      await settle(tester);
    }

    testWidgets('ADD NEW WALLET takes an initial amount, a name and an icon, and refuses a bad one', (tester) async {
      await show(tester, const WalletsScreen(), () async {});
      await tester.tap(find.text('ADD NEW WALLET'));
      await settle(tester);
      expect(find.text('Add new wallet'), findsOneWidget);
      expect(find.text('Not counted in any month\'s expense or income'), findsOneWidget);

      await tester.tap(find.text('SAVE'));
      await settle(tester);
      expect(find.text('Enter a name'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'cash'); // Cash exists, and case does not matter
      await tester.tap(find.text('SAVE'));
      await settle(tester);
      expect(find.text('"cash" is already a wallet'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Savings');
      await tester.enterText(find.widgetWithText(TextField, 'Initial amount'), '12.345');
      await tester.tap(find.text('SAVE'));
      await settle(tester);
      expect(find.text('Enter an amount like 250 or 250.50'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Initial amount'), '1500');
      await tester.tap(find.byTooltip('savings'));
      await tester.pump();
      await tester.tap(find.text('SAVE'));
      await settle(tester);
      expect(find.text('Add new wallet'), findsNothing);
      final saved = (await tester.runAsync(() => d.select(d.wallets).get()))!.last;
      expect((saved.name, saved.provider, saved.icon, saved.openingBalanceMinor), ('Savings', 'manual', 'savings', 150000));
      expect(find.text('Balance: Rs 1,500.00'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a card shows the balance and the month\'s spending and income, and Transfers move only the balance', (
      tester,
    ) async {
      await show(tester, const WalletsScreen(), () async {
        await d.addWallet('Savings', 'savings', 100000);
        await entry(2, 'credit', 25000, 'Income');
        await entry(2, 'debit', 5000, 'Food');
        await entry(2, 'debit', 99900, 'Transfers');
        await entry(2, 'debit', 7000, 'Food', at: DateTime(DateTime.now().year, DateTime.now().month - 1, 15));
      });
      expect(find.text('Balance: Rs 131.00'), findsOneWidget); // 1,000.00 + 250.00 - 50.00 - 999.00 - 70.00
      expect(find.text('-Rs 50.00'), findsOneWidget); // this month, without the transfer
      expect(find.text('+Rs 250.00'), findsOneWidget);
      expect(find.text('This month:'), findsNWidgets(2)); // Cash has the row too, with nothing in it
      expect(find.text('Balance: Rs 0.00'), findsOneWidget); // Cash
      await finish(tester);
    });

    testWidgets('Delete is offered for the user\'s wallets only, and Edit has no initial amount for a message wallet', (
      tester,
    ) async {
      await show(tester, const WalletsScreen(), () async {
        await d.addWallet('Savings', 'savings', 0);
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Meezan', provider: const Value('meezan')));
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Friend'));
      });
      expect(find.byType(PopupMenuButton<String>), findsNWidgets(4)); // Cash, Savings, Meezan, Friend
      final offered = <bool>[];
      for (var card = 0; card < 4; card++) {
        await openMenu(tester, card);
        offered.add(find.text('Delete').evaluate().isNotEmpty);
        await tester.tapAt(const Offset(2, 2)); // the barrier closes the menu
        await settle(tester);
      }
      expect(offered, [false, true, false, true]);

      await openMenu(tester, 2); // Meezan
      await tester.tap(find.text('Edit'));
      await settle(tester);
      expect(find.text('Edit wallet'), findsOneWidget);
      expect(find.text('Initial amount'), findsNothing);
      await tester.tap(find.text('CANCEL'));
      await settle(tester);

      await openMenu(tester, 1); // Savings
      await tester.tap(find.text('Edit'));
      await settle(tester);
      expect(find.text('Initial amount'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Emergency');
      await tester.tap(find.text('SAVE'));
      await settle(tester);
      expect(find.text('Emergency'), findsOneWidget);
      expect(find.text('Savings'), findsNothing);
      await finish(tester);
    });

    testWidgets('Delete says how many transactions go with the wallet, and asks first', (tester) async {
      await show(tester, const WalletsScreen(), () async {
        await d.addWallet('Savings', 'savings', 0);
        await entry(2, 'credit', 25000, 'Income');
        await entry(2, 'debit', 5000, 'Food');
      });
      Future<void> ask() async {
        await openMenu(tester, 1);
        await tester.tap(find.text('Delete'));
        await settle(tester);
      }

      await ask();
      expect(find.text('Delete "Savings"?'), findsOneWidget);
      expect(find.textContaining('2 transactions in it will be deleted too'), findsOneWidget);
      await tester.tap(find.text('CANCEL'));
      await settle(tester);
      expect(await tester.runAsync(() => d.select(d.wallets).get()), hasLength(2));

      await ask();
      await tester.tap(find.text('DELETE'));
      await settle(tester);
      expect((await tester.runAsync(() => d.select(d.wallets).get()))!.map((w) => w.name), ['Cash']);
      expect(await tester.runAsync(() => d.select(d.transactions).get()), isEmpty);
      expect(find.text('Savings'), findsNothing);
      await finish(tester);
    });
  });
}
