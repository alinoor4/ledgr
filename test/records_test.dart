// Search, filters and a record's details. A transfer is one card everywhere, so a filter or a search hit on one of its
// legs never shows half of it as an expense or an income.
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/money.dart';
import 'package:ledgr/screens/edit.dart';
import 'package:ledgr/screens/records.dart';
import 'package:ledgr/screens/search.dart';
import 'package:ledgr/screens/sync.dart';
import 'package:ledgr/sync.dart';
import 'package:ledgr/theme/app_theme.dart';
import 'package:ledgr/widgets.dart';

void main() {
  late AppDatabase d;
  late Map<String, int> cat; // category name → id
  late int nayapay;

  /// KFC from cash, money in from a message on NayaPay, and a transfer between them.
  Future<void> seed() async {
    d = AppDatabase(NativeDatabase.memory());
    db = d;
    cat = {for (final c in await d.select(d.categories).get()) c.name: c.id};
    nayapay = await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
    await d
        .into(d.transactions)
        .insert(
          TransactionsCompanion.insert(
            walletId: 1,
            direction: 'debit',
            amountMinor: 125050,
            categoryId: cat['Food']!,
            occurredAt: DateTime.now(),
            source: 'manual',
            counterparty: const Value('KFC'),
            note: const Value('dinner'),
          ),
        );
    await d
        .into(d.transactions)
        .insert(
          TransactionsCompanion.insert(
            walletId: nayapay,
            direction: 'credit',
            amountMinor: 50000,
            categoryId: cat['Miscellaneous']!,
            occurredAt: DateTime.now().subtract(const Duration(hours: 1)),
            source: 'notif',
            counterparty: const Value('Ahmed'),
            rawText: const Value('Rs. 500 received from AHMED. TID 998877'),
          ),
        );
    await saveTransfer(d, fromId: 1, toId: nayapay, minor: 3000, at: DateTime.now().subtract(const Duration(hours: 2)));
  }

  /// What a card is, for a test to read: who it names, or "From → To".
  String label((TxRow, TxRow?) card) =>
      card.$2 == null ? card.$1.tx.counterparty! : '${card.$1.wallet.name} → ${card.$2!.wallet.name}';

  test('the box finds names, notes, messages, categories, wallets and amounts; the filters narrow it', () async {
    await seed();
    final cards = pairTransfers(await d.getTx());
    List<String> found({String query = '', String? type, int? walletId, int? categoryId}) => [
      for (final c in cards)
        if (recordMatches(c, query: query, type: type, walletId: walletId, categoryId: categoryId)) label(c),
    ];
    final transfer = label(cards.firstWhere((c) => c.$2 != null));

    expect(found(), hasLength(3), reason: 'the transfer is one card');
    expect(found(query: 'kfc'), ['KFC']);
    expect(found(query: ' DINNER '), ['KFC']);
    expect(found(query: '998877'), ['Ahmed']); // the message itself
    expect(found(query: 'food'), ['KFC']);
    expect(found(query: '1,250'), ['KFC']); // as the card writes it
    expect(found(query: '1250.50'), ['KFC']);
    showDecimals = false; // the card then reads Rs 1,251
    addTearDown(() => showDecimals = true);
    expect(found(query: '1,251'), ['KFC']);
    expect(found(query: '1250.50'), ['KFC']); // the paisa still finds it
    expect(found(query: 'nayapay'), ['Ahmed', transfer]);
    expect(found(query: ','), hasLength(0));
    expect(found(type: 'expense'), ['KFC']); // not the transfer's debit leg
    expect(found(type: 'income'), ['Ahmed']); // nor its credit leg
    expect(found(type: 'transfer'), [transfer]);
    expect(found(walletId: 1), ['KFC', transfer]);
    expect(found(walletId: nayapay), ['Ahmed', transfer]);
    expect(found(categoryId: cat['Food']), ['KFC']);
    expect(found(query: 'kfc', walletId: nayapay), isEmpty);
    await d.close();
  });

  test('a month adds up what went out and what came in, and leaves transfers out', () async {
    await seed();
    expect(monthSum(await d.getTx()), (expense: 125050, income: 50000));
    await d.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(seed);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.theme, home: screen));
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(d.close);
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await settle(tester);
  }

  testWidgets('the search screen narrows as you type and with the chips and drop-downs', (tester) async {
    await show(tester, const SearchScreen());
    expect(find.byType(TransactionTile), findsNWidgets(3));
    await tester.enterText(find.byType(TextField), 'kfc');
    await settle(tester);
    expect(find.byType(TransactionTile), findsOneWidget);
    await tap(tester, find.byTooltip('Clear'));
    expect(find.byType(TransactionTile), findsNWidgets(3));
    await tap(tester, find.text('Transfer').first); // the pill, over the list
    expect(find.text('Cash → NayaPay'), findsOneWidget);
    expect(find.byType(TransactionTile), findsOneWidget);
    await tap(tester, find.text('All'));
    await tap(tester, find.text('All wallets'));
    await tap(tester, find.text('NayaPay').last);
    expect(find.byType(TransactionTile), findsNWidgets(2));
    await tap(tester, find.text('All categories'));
    await tap(tester, find.text('Food').last);
    expect(find.text('Nothing found.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('messages waiting for a look float over Records, and a tap opens Sync', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['ledgr/native', 'flutter.baseflow.com/permissions/methods']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null); // Sync asks the phone
      addTearDown(() => messenger.setMockMethodCallHandler(MethodChannel(name), null));
    }
    await show(tester, const Scaffold(body: RecordsScreen()));
    expect(find.textContaining('need'), findsNothing);
    await tester.runAsync(
      () => d
          .into(d.reviewItems)
          .insert(
            ReviewItemsCompanion.insert(
              source: 'sms',
              sourceRef: 'r1',
              sender: '8079',
              body: 'PKR 100 something',
              receivedAt: DateTime.now(),
            ),
          ),
    );
    await settle(tester);
    expect(find.text('1 payment needs a look'), findsOneWidget);
    await tap(tester, find.text('1 payment needs a look'));
    expect(find.byType(SyncScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a tap on a card shows its details, with Edit and Delete', (tester) async {
    await show(tester, const Scaffold(body: RecordsScreen()));
    await tap(tester, find.text('Ahmed'));
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Income')), findsOneWidget);
    for (final line in ['Wallet: NayaPay', 'Category: Miscellaneous', 'Name: Ahmed', 'Source: Notification']) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
    expect(find.text('Rs. 500 received from AHMED. TID 998877'), findsOneWidget);
    await tap(tester, find.text('Edit'));
    expect(find.byType(EditScreen), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('Cancel'));

    await tap(tester, find.text('KFC'));
    expect(find.text('Note: dinner'), findsOneWidget);
    await tap(tester, find.byTooltip('Delete'));
    expect(find.text('Delete this transaction?'), findsOneWidget);
    await tap(tester, find.text('Delete').last);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('KFC'), findsNothing);
    expect(await tester.runAsync(() => d.getTx()), hasLength(3)); // Ahmed's and the transfer's two legs
    await finish(tester);
  });

  testWidgets('a transfer\'s details name both wallets, and Delete removes both legs', (tester) async {
    await show(tester, const Scaffold(body: RecordsScreen()));
    await tap(tester, find.text('Cash → NayaPay'));
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Transfer')), findsOneWidget);
    expect(find.text('From: Cash'), findsOneWidget);
    expect(find.text('To: NayaPay'), findsOneWidget);
    expect(find.text('Source: Added as a transfer'), findsOneWidget);
    await tap(tester, find.byTooltip('Delete'));
    expect(find.text('Delete this transfer?'), findsOneWidget);
    await tap(tester, find.text('Delete').last);
    expect(find.text('Cash → NayaPay'), findsNothing);
    expect(await tester.runAsync(() => d.getTx()), hasLength(2));
    await finish(tester);
  });
}
