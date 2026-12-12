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

  /// Taps [label] on the pills: a page of Analysis or Categories (Expense, Income, Net flow), or a form's choice.
  Future<void> page(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: find.byWidgetPredicate((w) => w is PillTabs), matching: find.text(label)));
    await settle(tester);
  }

  testWidgets('a budget card is amber from 80% of its limit and coral over it', (tester) async {
    await show(tester, const BudgetsScreen(), () async {
      await spend('Food', 85000);
      await spend('Bills', 120000);
      await spend('Transport', 30000); // no limit, so left out of the month's figures
      await d.setBudget(cat['Food']!, DateTime.now(), 100000);
      await d.setBudget(cat['Bills']!, DateTime.now(), 100000);
    });

    final bars = tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect([for (final b in bars) b.color], [AppColors.warningFill, AppColors.expenseFill]);
    expect(find.text('Rs 150.00 left'), findsOneWidget); // Food
    expect(find.text('Rs 200.00 over'), findsOneWidget); // Bills
    // the two limits together, against only what went out of their own categories (Transport's too would make it 350)
    expect(find.text('of Rs 2,000.00 budget'), findsOneWidget);
    expect(find.text('Over budget by'), findsOneWidget);
    expect(find.text('Rs 50.00'), findsOneWidget);
    expect(find.text('Set budget'), findsNWidgets(4)); // Transport, Shopping, Mobile, Other
    expect(find.text('Spent Rs 300.00'), findsOneWidget); // Transport
    await finish(tester);
  });

  testWidgets('Set budget refuses a zero and saves the amount typed', (tester) async {
    await show(tester, const BudgetsScreen(), () async {});

    await tester.tap(find.text('Set budget').first); // Food
    await settle(tester);
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('The amount must be more than zero'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '1250.5');
    await tester.tap(find.text('Save'));
    await settle(tester);
    final saved = await tester.runAsync(() => d.select(d.budgets).get());
    expect([for (final b in saved!) (b.categoryId, b.monthlyLimitMinor)], [(cat['Food'], 125050)]);
    expect(find.textContaining(' over'), findsNothing);
    expect(find.text('Rs 1,250.50'), findsOneWidget); // what remains of the month's budget
    await finish(tester);
  });

  testWidgets('a tap on a budget card changes its limit, or removes it', (tester) async {
    await show(tester, const BudgetsScreen(), () async => d.setBudget(cat['Food']!, DateTime.now(), 100000));
    await tester.tap(find.text('Food'));
    await settle(tester);
    expect(tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text, '1000');
    await tester.enterText(find.byType(TextFormField), '800');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Rs 800.00 left'), findsOneWidget);

    await tester.tap(find.text('Food'));
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(await tester.runAsync(() => d.select(d.budgets).get()), isEmpty);
    expect(find.text('No budgets this month yet. Set one below.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a limit is for one month: the next month starts with none, and the dialog names its month', (
    tester,
  ) async {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    await show(tester, const BudgetsScreen(), () async {
      await spend('Food', 85000);
      await d.setBudget(cat['Food']!, now, 100000);
    });
    expect(find.text('Set budget'), findsNWidgets(5)); // all but Food

    await tester.tap(find.byTooltip('Next month'));
    await settle(tester);
    expect(find.text('No budgets this month yet. Set one below.'), findsOneWidget);
    expect(find.text('Set budget'), findsNWidgets(6));
    await tester.tap(find.text('Set budget').first); // Food
    await settle(tester);
    expect(find.text('Month: ${DateFormat('MMMM yyyy').format(next)}'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '500');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final saved = await tester.runAsync(() => d.select(d.budgets).get());
    expect({for (final b in saved!) b.month: b.monthlyLimitMinor}, {monthKey(now): 100000, monthKey(next): 50000});
    await tester.tap(find.byTooltip('Previous month'));
    await settle(tester);
    // this month's limit is back: on its card, and as the month's total
    expect(find.text('Rs 850.00 of Rs 1,000.00'), findsOneWidget);
    expect(find.text('of Rs 1,000.00 budget'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('the category form refuses a name in use, then saves the new name and icon', (tester) async {
    await show(tester, const CategoriesScreen(), () async => d.addCategory('Rent', 'home'));

    await tester.tap(find.byType(PopupMenuButton<String>));
    await settle(tester);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(find.text('Edit category'), findsOneWidget);
    expect(find.byType(PillTabs<String>), findsNothing); // a category keeps the type it was added with

    await tester.enterText(find.byType(TextField), 'food'); // Food exists, and case does not matter
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('"food" is already a category'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Housing');
    await tester.tap(find.byTooltip('school'));
    await tester.pump();
    await tester.tap(find.text('Save'));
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

  testWidgets('Add category starts on the tab\'s type, and the screen moves to the type saved', (tester) async {
    await show(tester, const CategoriesScreen(), () async {});
    Future<void> add(String name, {String? type}) async {
      await tester.tap(find.text('Add category'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), name);
      if (type != null) await page(tester, type);
      await tester.tap(find.text('Save'));
      await settle(tester);
    }

    await add('Rent'); // from Expense, the first tab
    await page(tester, 'Income');
    await add('Pension');
    expect(find.text('Pension'), findsOneWidget);
    await add('Bonus', type: 'Expense'); // from Income, switched in the form
    expect(find.text('Expense categories'), findsOneWidget);
    expect(find.text('Bonus'), findsOneWidget);
    final rows = await tester.runAsync(() => d.select(d.categories).get());
    expect(
      {for (final c in rows!.skip(15)) c.name: c.type}, // after the seeded ones
      {'Rent': 'expense', 'Pension': 'income', 'Bonus': 'expense'},
    );
    await finish(tester);
  });

  testWidgets('each tab lists its own categories, and Transfers is on neither (a transfer has no category)', (
    tester,
  ) async {
    await show(tester, const CategoriesScreen(), () async {
      await d.addCategory('Rent', 'home');
    });
    void inOrder(List<Finder> rows) {
      final ys = [for (final f in rows) tester.getTopLeft(f).dy];
      expect(ys, orderedEquals([...ys]..sort()), reason: 'in this order, top to bottom');
      expect(ys.toSet(), hasLength(ys.length));
    }

    inOrder([
      for (final name in ['Food', 'Transport', 'Bills', 'Shopping', 'Mobile', 'Other', 'Rent']) find.text(name),
      find.text('Learned merchants'),
    ]);
    expect(find.text('Salary'), findsNothing);
    expect(find.text('Transfers'), findsNothing);

    await page(tester, 'Income');
    // 'Income' is the tab's pill too, above the list.
    inOrder([find.text('Income').last, find.text('Salary'), find.text('Business'), find.text('Miscellaneous')]);
    expect(find.text('Transfers'), findsNothing);
    expect(find.text('Rent'), findsNothing);
    expect(find.text('Food'), findsNothing);
    await finish(tester);
  });

  testWidgets('only the user\'s own categories have a menu, and learned merchants are listed', (tester) async {
    await show(tester, const CategoriesScreen(), () async {
      await d.addCategory('Rent', 'home');
      await d
          .into(d.merchantCategories)
          .insert(MerchantCategoriesCompanion.insert(merchant: 'careem', categoryId: cat['Transport']!));
    });

    expect(find.text('Built in'), findsNWidgets(6)); // the expense six
    expect(find.text('Rent'), findsOneWidget);
    expect(find.byType(PopupMenuButton<String>), findsOneWidget);
    expect(find.text('careem'), findsOneWidget);
    await finish(tester);
  });

  group('analysis', () {
    final now = DateTime.now();

    /// [text] on the flow line's axes (the month trend over it names months too).
    Finder axis(String text) => find.descendant(of: find.byType(LineChart), matching: find.text(text));

    test('the line under a total says how far it moved, and whether that is good news', () {
      expect(comparison(916, 1000, debit: true, against: 'November'), (text: '−8.4% vs November', good: true));
      expect(comparison(1084, 1000, debit: true, against: 'November'), (text: '+8.4% vs November', good: false));
      expect(comparison(1084, 1000, debit: false, against: 'November'), (text: '+8.4% vs November', good: true));
      expect(comparison(0, 500, debit: false, against: 'November'), (text: '−100.0% vs November', good: false));
      expect(comparison(10001, 10000, debit: true, against: 'November'), (text: 'No change vs November', good: null));
      expect(comparison(500, 0, debit: true, against: 'November'), isNull); // nothing to measure against
      expect(comparison(0, 0, debit: true, against: 'November'), isNull);
    });

    testWidgets('the overviews show this month by category, without Transfers', (tester) async {
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000);
        await spend('Bills', 25000);
        await spend('Transfers', 90000);
        await spend('Shopping', 50000, at: DateTime(now.year, now.month - 1, 15)); // last month
        await spend('Miscellaneous', 200000, credit: true);
      });
      expect(find.text('Rs 1,000.00'), findsOneWidget); // the total
      expect(find.text('Food'), findsNWidgets(2)); // in the donut's legend and in its row
      expect(find.text('75.0%'), findsOneWidget);
      expect(find.text('25.0%'), findsOneWidget);
      expect(find.text('Transfers'), findsNothing);
      expect(find.text('Shopping'), findsNothing);

      await page(tester, 'Income');
      expect(find.text('+Rs 2,000.00'), findsOneWidget);
      expect(find.text('100.0%'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('the total is set against the same days of the month before', (tester) async {
      final month = Period.of(PeriodKind.month, now);
      final name = DateFormat.MMMM().format(month.shift(-1).start);
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000, at: DateTime(now.year, now.month, 1, 10));
        await spend('Food', 50000, at: DateTime(now.year, now.month - 1, 1, 10));
      });
      // all of the month before on the last day of a month at least as long
      final against = month.previous(now).partial ? 'the same days of $name' : name;
      expect(find.text('+50.0% vs $against'), findsOneWidget);

      await tester.tap(find.byTooltip('Next month'));
      await settle(tester);
      expect(find.textContaining(' vs '), findsNothing); // nothing has happened in it yet
      await finish(tester);
    });

    testWidgets('the flow adds up each day on the calendar', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester, const AnalysisScreen(), () async {
        await spend('Food', 75000, at: DateTime(now.year, now.month, 1, 10));
        await spend('Bills', 1200000, at: DateTime(now.year, now.month, 1, 12));
      });
      expect(find.text('-12.8K'), findsOneWidget); // Rs 12,750 on the 1st
      for (final day in [1, 7, 14, 21, 28]) {
        expect(axis('${DateFormat.MMM().format(now)} $day'), findsOneWidget, reason: 'axis label for day $day');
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
      expect(find.text('75.0%'), findsNWidgets(2)); // its row, and the middle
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
      final data = tester.widget<LineChart>(find.byType(LineChart)).data;
      final first = data.lineBarsData.single.spots.first; // the 1st
      final items = data.lineTouchData.touchTooltipData.getTooltipItems([
        LineBarSpot(data.lineBarsData.single, 0, first),
      ]);
      expect(items.single!.text, '${DateFormat.MMM().format(now)} 1\nRs 12,750.00');
      await finish(tester);
    });

    testWidgets('Net flow gives what was kept, and every wallet what went out and what came in', (tester) async {
      await show(tester, const AnalysisScreen(), () async {
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
        await spend('Food', 75000);
        await spend('Miscellaneous', 200000, credit: true);
      });
      await page(tester, 'Net flow');
      expect(find.text('+Rs 1,250.00'), findsOneWidget);
      // the months over the wallets have the same figures, so only the wallets' own are counted
      Finder pill(String text) => find.descendant(of: find.byType(SpentReceived), matching: find.text(text));
      expect(pill('-Rs 750.00'), findsOneWidget); // Cash
      expect(pill('+Rs 2,000.00'), findsOneWidget);
      expect(pill('-Rs 0.00'), findsOneWidget); // NayaPay
      expect(pill('+Rs 0.00'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Last 6 months shows the six months up to the one shown', (tester) async {
      await show(tester, const AnalysisScreen(), () async => spend('Food', 100000));
      await page(tester, 'Net flow');
      for (var i = 0; i < 6; i++) {
        expect(find.text(DateFormat.MMM().format(DateTime(now.year, now.month - i))), findsOneWidget);
      }
      await finish(tester);
    });

    group('periods', () {
      /// Opens the lengths on the period's name and picks one.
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
        expect(find.text('Rs 750.00'), findsOneWidget); // the total, for the month to begin with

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
        expect(find.text(week.label), findsOneWidget); // the bar
        expect(tester.widget<Table>(find.byType(Table)).children, hasLength(2)); // Sun…Sat, then the week
        for (final x in [0, 3, 6]) {
          expect(axis(DateFormat('MMM d').format(week.day(x))), findsOneWidget, reason: 'axis label for day $x');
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
        for (var i = 0; i < 3; i++) {
          final month = DateTime(now.year, now.month - i);
          expect(axis(DateFormat.MMM().format(month)), findsOneWidget, reason: 'axis label for $month');
          expect(find.text(DateFormat('MMMM y').format(month)), findsOneWidget, reason: 'the total for $month');
        }
        Finder total(int back, String amount) => find.descendant(
          of: find.widgetWithText(Row, DateFormat('MMMM y').format(DateTime(now.year, now.month - back))),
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
        expect(find.text('${now.year}'), findsOneWidget); // the bar
        for (var m = 1; m <= 12; m++) {
          final month = DateTime(now.year, m);
          expect(find.text(DateFormat('MMMM y').format(month)), findsOneWidget, reason: 'the total for $month');
          expect(axis(DateFormat.MMM().format(month)), m.isOdd ? findsOneWidget : findsNothing, reason: 'axis $m');
        }
        final thisMonth = find.widgetWithText(Row, DateFormat('MMMM y').format(now)); // where Food was spent
        expect(find.descendant(of: thisMonth, matching: find.text('-Rs 750.00')), findsOneWidget);
        await finish(tester);
      });

      testWidgets('Last 6 months ends with the last month of the period', (tester) async {
        await show(tester, const AnalysisScreen(), () async => spend('Food', 100000));
        await length(tester, 'Year');
        await page(tester, 'Net flow');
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
        await page(tester, 'Income');
        expect(find.text('No income in ${week.label}.'), findsOneWidget);
        await finish(tester);
      });
    });
  });

  group('the add form', () {
    /// Opens [screen] from a button, as the app does, so Save has somewhere to go back to.
    Widget opener(Widget Function() screen) => Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen())),
        child: const Text('OPEN'),
      ),
    );

    /// Expense, Income, Transfer: which can be picked.
    List<bool> enabled(WidgetTester tester) {
      final pills = tester.widget<PillTabs<String>>(find.byType(PillTabs<String>));
      return [for (final (v, _) in pills.items) !pills.disabled.contains(v)];
    }

    testWidgets('the keypad types the amount, and a transfer needs both wallets', (tester) async {
      await show(tester, opener(() => const EditScreen()), () async {
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
      });
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      for (final k in ['0', '4', '0', '0', '.']) {
        await tester.tap(find.text(k).last); // the key, not the amount over the keypad
        await tester.pump();
      }
      expect(find.text('400.'), findsOneWidget); // a leading 0 is replaced; "400." saves as 400
      expect(find.text('+'), findsNothing); // no operators

      await tester.tap(find.text('Transfer'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(find.text('Pick the two wallets the money moved between'), findsOneWidget);
      await tester.tap(find.text('To').last); // the button under its label
      await settle(tester);
      await tester.tap(find.text('NayaPay'));
      await settle(tester);
      await tester.tap(find.text('Save'));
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
      // unsigned: money moved, not spent
      expect(find.descendant(of: find.byType(TransactionTile), matching: find.text('Rs 500.00')), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a review item can\'t be a transfer until it is saved', (tester) async {
      await show(tester, const EditScreen(draft: Draft(amountMinor: 50000, sourceRef: 'r1')), () async {});
      expect(enabled(tester), [true, true, false]); // Expense, Income, Transfer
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

    /// The Category field is the second outlined button on the form (Account is the first).
    String? chosen(WidgetTester tester) =>
        tester.widget<Text>(find.descendant(of: find.byType(OutlinedButton).at(1), matching: find.byType(Text))).data;

    /// Opens the category sheet, reads the names on it, and closes it again by tapping outside.
    Future<List<String?>> offered(WidgetTester tester) async {
      await tester.tap(find.byType(OutlinedButton).at(1));
      await settle(tester);
      final names = [
        for (final t in tester.widgetList<Text>(
          find.descendant(of: find.byType(GridView), matching: find.byType(Text)),
        ))
          t.data,
      ];
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      return names;
    }

    testWidgets('the category picker offers the ones for the type, and the category follows a change of type', (
      tester,
    ) async {
      await show(tester, opener(() => const EditScreen()), () async {
        await d.addCategory('Rent', 'home');
      });
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      Future<void> type(String label) async {
        await tester.tap(find.text(label));
        await tester.pump();
      }

      expect(chosen(tester), 'Other');
      // Transfers is no category to pick: Transfer at the top makes one.
      expect(await offered(tester), ['Food', 'Transport', 'Bills', 'Shopping', 'Mobile', 'Other', 'Rent']);

      await type('Income');
      expect(chosen(tester), 'Miscellaneous');
      expect(await offered(tester), [
        'Salary',
        'Business',
        'Freelance',
        'Gifts',
        'Refunds',
        'Rental',
        'Profit',
        'Miscellaneous',
      ]);

      await tester.tap(find.byType(OutlinedButton).at(1)); // pick Salary
      await settle(tester);
      await tester.tap(find.text('Salary'));
      await settle(tester);
      expect(chosen(tester), 'Salary');
      await type('Expense'); // an income category doesn't suit an expense
      expect(chosen(tester), 'Other');
      await finish(tester);
    });

    testWidgets('Add new category in the picker opens the form on the type, and picks what it saves', (tester) async {
      await show(tester, opener(() => const EditScreen()), () async {});
      await tester.tap(find.text('OPEN'));
      await settle(tester);
      await tester.tap(find.text('Income'));
      await tester.pump();
      await tester.tap(find.byType(OutlinedButton).at(1));
      await settle(tester);
      await tester.tap(find.text('Add new category'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Tutoring');
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(chosen(tester), 'Tutoring');
      final added = (await tester.runAsync(() => d.select(d.categories).get()))!.last;
      expect((added.name, added.type), ('Tutoring', 'income'));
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
      expect(await offered(tester), [
        'Other',
        'Salary',
        'Business',
        'Freelance',
        'Gifts',
        'Refunds',
        'Rental',
        'Profit',
        'Miscellaneous',
      ]);

      await tester.tap(find.text('Save'));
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

    /// [f] inside the card of the wallet named [wallet].
    Finder inCard(String wallet, Finder f) => find.descendant(
      of: find.ancestor(of: find.text(wallet), matching: find.byType(InkWell)).first,
      matching: f,
    );

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Save'));
      await settle(tester);
    }

    testWidgets('Add wallet takes an initial amount, a name and a type, and refuses a bad one', (tester) async {
      await show(tester, const WalletsScreen(), () async {});
      await tester.tap(find.text('Add wallet'));
      await settle(tester);
      expect(find.widgetWithText(AppBar, 'Add wallet'), findsOneWidget);
      expect(find.text('Not counted in any month\'s expense or income'), findsOneWidget);
      expect(find.text('Credit limit (optional)'), findsNothing); // a card's only

      await save(tester);
      expect(find.text('Enter a name'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'cash'); // Cash exists, and case does not matter
      await save(tester);
      expect(find.text('"cash" is already a wallet'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Jar');
      await tester.enterText(find.widgetWithText(TextField, 'Initial amount'), '12.345');
      await save(tester);
      expect(find.text('Enter an amount like 250 or 250.50'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Initial amount'), '1500');
      await tester.enterText(find.widgetWithText(TextField, 'Notes (optional)'), '  Under the bed  ');
      await tester.tap(find.text('Savings')); // the type picks its icon too
      await tester.pump();
      await save(tester);
      expect(find.widgetWithText(AppBar, 'Add wallet'), findsNothing);
      final saved = (await tester.runAsync(() => d.select(d.wallets).get()))!.last;
      expect(
        (
          saved.name,
          saved.provider,
          saved.icon,
          saved.openingBalanceMinor,
          saved.type,
          saved.notes,
          saved.includeInNet,
        ),
        ('Jar', 'manual', 'savings', 150000, 'savings', 'Under the bed', true),
      );
      expect(inCard('Jar', find.text('Rs 1,500.00')), findsOneWidget);
      expect(inCard('Jar', find.text('Savings')), findsOneWidget);
      await finish(tester);
    });

    testWidgets("a credit card's amount owed is kept below zero, its limit shows what is left, and it can stay out of "
        'the net balance', (tester) async {
      await show(tester, const WalletsScreen(), () async {});
      await tester.tap(find.text('Add wallet'));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Visa');
      await tester.tap(find.text('Credit card'));
      await tester.pump();
      expect(find.text('Initial amount'), findsNothing);
      await tester.enterText(find.widgetWithText(TextField, 'Amount owed'), '12500');
      await tester.enterText(find.widgetWithText(TextField, 'Credit limit (optional)'), '50000');
      await tester.tap(find.text('Include in net balance'));
      await tester.pump();
      await save(tester);

      final visa = (await tester.runAsync(() => d.select(d.wallets).get()))!.last;
      expect(
        (visa.type, visa.icon, visa.openingBalanceMinor, visa.creditLimitMinor, visa.includeInNet),
        ('card', 'credit_card', -1250000, 5000000, false),
      );
      expect(find.text('Credit card · Rs 37,500.00 available · Not in net balance'), findsOneWidget);
      // On its card only: the net balance over the list leaves it out.
      expect(find.text('-Rs 12,500.00'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await settle(tester);
      await tester.tap(find.text('Edit'));
      await settle(tester);
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Amount owed')).controller!.text, '12500');
      expect(
        tester.widget<TextField>(find.widgetWithText(TextField, 'Credit limit (optional)')).controller!.text,
        '50000',
      );
      await finish(tester);
    });

    testWidgets('a wallet made a credit card keeps the number shown, as what it owes, and loses its limit going back', (
      tester,
    ) async {
      await show(
        tester,
        const WalletsScreen(),
        () async => d.addWallet('Jar', 'account_balance', 150000, type: 'bank'),
      );
      Future<void> editAs(String type) async {
        await tester.tap(find.byType(PopupMenuButton<String>).last); // Jar's, after Cash's
        await settle(tester);
        await tester.tap(find.text('Edit'));
        await settle(tester);
        await tester.tap(find.text(type));
        await tester.pump();
      }

      Future<(int, int?, String?)> jar() async {
        final w = (await tester.runAsync(() => d.select(d.wallets).get()))!.last;
        return (w.openingBalanceMinor, w.creditLimitMinor, w.type);
      }

      await editAs('Credit card');
      // What the label says is what is saved: the same 1500, now owed.
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Amount owed')).controller!.text, '1500');
      await tester.enterText(find.widgetWithText(TextField, 'Credit limit (optional)'), '5000');
      await save(tester);
      expect(await jar(), (-150000, 500000, 'card'));

      await editAs('Bank');
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Initial amount')).controller!.text, '1500');
      expect(find.text('Credit limit (optional)'), findsNothing);
      await save(tester);
      expect(await jar(), (150000, null, 'bank'));
      await finish(tester);
    });

    testWidgets('a card shows the balance, with transfers and earlier months in it, or that there is none yet', (
      tester,
    ) async {
      await show(tester, const WalletsScreen(), () async {
        await d.addWallet('Savings', 'savings', 100000);
        await entry(2, 'credit', 25000, 'Miscellaneous');
        await entry(2, 'debit', 5000, 'Food');
        await entry(2, 'debit', 99900, 'Transfers');
        await entry(2, 'debit', 7000, 'Food', at: DateTime(DateTime.now().year, DateTime.now().month - 1, 15));
        await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Meezan', provider: const Value('meezan')));
      });
      expect(inCard('Savings', find.text('Rs 131.00')), findsOneWidget); // 1,000.00 + 250.00 - 50.00 - 999.00 - 70.00
      expect(inCard('Cash', find.text('Rs 0.00')), findsOneWidget);
      expect(inCard('Meezan', find.text('No balance yet')), findsOneWidget); // no message has quoted one
      expect(inCard('Meezan', find.text('Bank')), findsOneWidget); // its provider's kind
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
      expect(find.widgetWithText(AppBar, 'Edit wallet'), findsOneWidget);
      expect(find.text('Initial amount'), findsNothing);
      await tester.tap(find.byType(CloseButton));
      await settle(tester);

      await openMenu(tester, 1); // Savings
      await tester.tap(find.text('Edit'));
      await settle(tester);
      expect(find.text('Initial amount'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Emergency');
      await save(tester);
      expect(find.text('Emergency'), findsOneWidget);
      expect(find.text('Savings'), findsNothing);
      await finish(tester);
    });

    testWidgets('Delete says how many transactions go with the wallet, and asks first', (tester) async {
      await show(tester, const WalletsScreen(), () async {
        await d.addWallet('Savings', 'savings', 0);
        await entry(2, 'credit', 25000, 'Miscellaneous');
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
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(await tester.runAsync(() => d.select(d.wallets).get()), hasLength(2));

      await ask();
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect((await tester.runAsync(() => d.select(d.wallets).get()))!.map((w) => w.name), ['Cash']);
      expect(await tester.runAsync(() => d.select(d.transactions).get()), isEmpty);
      expect(find.text('Savings'), findsNothing);
      await finish(tester);
    });
  });
}
