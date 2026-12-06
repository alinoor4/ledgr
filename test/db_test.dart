// The database layer on the laptop: in-memory drift, which also runs on the SQLCipher library the
// build picks (pubspec `hooks`), so a schema or SQL mistake shows up here before it reaches a phone.
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';

final _from = DateTime(2026, 12);
final _to = DateTime(2027, 1);

void main() {
  late AppDatabase d;
  setUp(() => d = AppDatabase(NativeDatabase.memory()));
  tearDown(() => d.close());

  Future<int> categoryId(String name) async =>
      (await d.select(d.categories).get()).firstWhere((c) => c.name == name).id;

  Future<void> add(String direction, int minor, String category, {String? ref, DateTime? at}) async =>
      d.into(d.transactions).insert(
        TransactionsCompanion.insert(
          walletId: 1,
          direction: direction,
          amountMinor: minor,
          categoryId: await categoryId(category),
          occurredAt: at ?? DateTime(2026, 12, 5, 12),
          source: ref == null ? 'manual' : 'sms',
          sourceRef: ref == null ? const Value.absent() : Value(ref),
        ),
      );

  test('the library is SQLCipher, as the pubspec hook asks', () async {
    expect(await d.customSelect('PRAGMA cipher_version').get(), isNotEmpty);
  });

  test('seeds the eight categories and the Cash wallet', () async {
    final cats = await d.select(d.categories).get();
    expect(cats.map((c) => c.name), ['Food', 'Transport', 'Bills', 'Shopping', 'Mobile', 'Transfers', 'Income', 'Other']);
    expect(cats.singleWhere((c) => c.excludeFromTotals).name, 'Transfers');
    expect((await d.select(d.wallets).get()).single.name, 'Cash');
  });

  test('balance counts transfers, totals and spending do not', () async {
    await add('credit', 200000, 'Income');
    await add('debit', 50050, 'Food');
    await add('debit', 30000, 'Transfers');

    expect((await d.watchBalances().first).single.balance, 200000 - 50050 - 30000);
    expect(await d.watchTotals(_from, _to).first, (expense: 50050, income: 200000));
    final spend = await d.watchSpend(_from, _to).first;
    expect([for (final s in spend) (s.category.name, s.total)], [('Food', 50050)]);
    expect(await d.watchTotals(DateTime(2027), DateTime(2027, 2)).first, (expense: 0, income: 0));
  });

  test('a stream refreshes when a transaction is added, edited and deleted', () async {
    final seen = <({int expense, int income})>[];
    final sub = d.watchTotals(_from, _to).listen(seen.add);
    Future<void> settle() => Future.delayed(const Duration(milliseconds: 50));

    await settle();
    await add('debit', 1000, 'Food');
    await settle();
    final row = (await d.select(d.transactions).get()).single;
    await d.update(d.transactions).replace(row.copyWith(amountMinor: 2500));
    await settle();
    await (d.delete(d.transactions)..where((t) => t.id.equals(row.id))).go();
    await settle();
    await sub.cancel();

    expect(seen, [
      (expense: 0, income: 0),
      (expense: 1000, income: 0),
      (expense: 2500, income: 0),
      (expense: 0, income: 0),
    ]);
  });

  test('two manual entries are fine, the same SMS twice is not', () async {
    await add('debit', 100, 'Food');
    await add('debit', 100, 'Food');
    await add('debit', 100, 'Food', ref: '7:1700000000000');
    expect(add('debit', 100, 'Food', ref: '7:1700000000000'), throwsA(anything));
  });

  test('the newest transaction comes first and carries its category and wallet', () async {
    await add('debit', 100, 'Food');
    await d.into(d.transactions).insert(
      TransactionsCompanion.insert(
        walletId: 1,
        direction: 'credit',
        amountMinor: 900,
        categoryId: await categoryId('Income'),
        occurredAt: DateTime(2026, 12, 6),
        source: 'manual',
      ),
    );
    final rows = await d.watchTx().first;
    expect([for (final r in rows) (r.tx.amountMinor, r.category.name, r.wallet.name)], [(900, 'Income', 'Cash'), (100, 'Food', 'Cash')]);
  });

  test('a month is [from, to): its first instant is in, the next month\'s first instant is out', () async {
    await add('debit', 1, 'Food', at: DateTime(2026, 11, 30, 23, 59));
    await add('debit', 2, 'Food', at: _from);
    await add('debit', 3, 'Food', at: DateTime(2026, 12, 31, 23, 59));
    await add('debit', 4, 'Food', at: _to);
    expect([for (final r in await d.watchTx(from: _from, to: _to).first) r.tx.amountMinor], [3, 2]);
    expect(await d.watchTx().first, hasLength(4));
  });

  test('a balance is what the wallet\'s latest message quoted; Cash adds up; any other wallet has none yet', () async {
    await add('credit', 200000, 'Income');
    await add('debit', 50050, 'Food');
    final meezan = await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'Meezan', provider: const Value('meezan')));
    Future<Map<String, int?>> balances() async => {for (final b in await d.watchBalances().first) b.wallet.name: b.balance};
    Future<void> quote(int walletId, int minor) =>
        (d.update(d.wallets)..where((w) => w.id.equals(walletId))).write(WalletsCompanion(lastBalanceMinor: Value(minor)));

    expect(await balances(), {'Cash': 149950, 'Meezan': null});
    await quote(meezan, 777700);
    expect(await balances(), {'Cash': 149950, 'Meezan': 777700});
    await quote(1, 5); // a quote wins over adding up, for any wallet
    expect((await balances())['Cash'], 5);
  });

  test('a user category is added, renamed and deleted; deleting moves its rows to Other and drops its budget; the built-in ones refuse', () async {
    await d.addCategory('Rent', 'home');
    final rent = (await d.select(d.categories).get()).firstWhere((c) => c.name == 'Rent');
    expect(await d.categoryNameTaken('rent'), isTrue); // ignoring case
    expect(await d.categoryNameTaken('Rent', exceptId: rent.id), isFalse); // itself doesn't count
    await d.editCategory(rent.id, 'Housing', 'home');
    expect(await d.categoryNameTaken('Rent'), isFalse);

    await add('debit', 100, 'Housing');
    await d.into(d.merchantCategories).insert(MerchantCategoriesCompanion.insert(merchant: 'landlord', categoryId: rent.id));
    await d.setBudget(rent.id, 5000000);
    await d.deleteCategory(rent.id);

    final other = await categoryId('Other');
    expect((await d.select(d.transactions).get()).single.categoryId, other);
    expect((await d.select(d.merchantCategories).get()).single.categoryId, other);
    expect(await d.select(d.budgets).get(), isEmpty);
    expect((await d.select(d.categories).get()).any((c) => c.name == 'Housing'), isFalse);

    final food = await categoryId('Food');
    await expectLater(d.deleteCategory(food), throwsStateError);
    await expectLater(d.editCategory(food, 'Dining', 'restaurant'), throwsStateError);
    expect(await d.categoryNameTaken('Food'), isTrue);
  });

  test('category totals split what went out from what came in', () async {
    await add('debit', 1000, 'Food');
    await add('debit', 500, 'Food');
    await add('credit', 200, 'Food');
    await add('debit', 700, 'Bills', at: DateTime(2026, 11, 30)); // last month
    final totals = {for (final t in await d.watchCategoryTotals(_from, _to).first) t.category.name: (t.spent, t.received)};
    expect(totals['Food'], (1500, 200));
    expect(totals['Bills'], (0, 0));
    expect(totals, hasLength(8)); // every category is listed, used or not
  });

  test('a budget is set, replaced and cleared; its row shows the month\'s spending and skips Transfers and Income', () async {
    await add('debit', 1000, 'Food');
    await add('debit', 500, 'Food');
    await add('credit', 200, 'Food'); // money in is not spending
    await add('debit', 700, 'Bills', at: DateTime(2026, 11, 30)); // last month
    await add('debit', 9000, 'Transfers');
    Future<Map<String, (int?, int)>> rows() async => {
      for (final r in await d.watchBudgetRows(_from, _to).first) r.category.name: (r.limit, r.spent),
    };

    expect((await rows()).keys, ['Food', 'Transport', 'Bills', 'Shopping', 'Mobile', 'Other']);
    final food = await categoryId('Food');
    await d.setBudget(food, 300000);
    await d.setBudget(food, 400000);
    expect(await rows(), containsPair('Food', (400000, 1500)));
    expect(await rows(), containsPair('Bills', (null, 0)));
    await d.clearBudget(food);
    expect(await rows(), containsPair('Food', (null, 1500)));
  });

  test('learned merchants are listed with their category and can be forgotten', () async {
    await d.into(d.merchantCategories).insert(MerchantCategoriesCompanion.insert(merchant: 'careem', categoryId: await categoryId('Transport')));
    expect([for (final l in await d.watchLearned().first) (l.merchant, l.category.name)], [('careem', 'Transport')]);
    await d.forgetMerchant('careem');
    expect(await d.watchLearned().first, isEmpty);
  });

  test('the monthly series runs oldest first, keeps empty months and leaves out transfers and other months', () async {
    await add('debit', 100, 'Food', at: DateTime(2026, 9, 30, 23, 59)); // before the window
    await add('debit', 200, 'Food', at: DateTime(2026, 10)); // the window's first instant
    await add('credit', 900, 'Income', at: DateTime(2026, 12, 6));
    await add('debit', 50, 'Food', at: DateTime(2026, 12, 6));
    await add('debit', 30000, 'Transfers', at: DateTime(2026, 12, 6));
    final series = await d.watchMonthly(DateTime(2026, 12, 15), 3).first;
    expect([for (final m in series) (m.month, m.expense, m.income)], [
      (DateTime(2026, 10), 200, 0),
      (DateTime(2026, 11), 0, 0),
      (DateTime(2026, 12), 50, 900),
    ]);
    final overNewYear = await d.watchMonthly(DateTime(2027, 1), 3).first;
    expect([for (final m in overNewYear) m.month], [DateTime(2026, 11), DateTime(2026, 12), DateTime(2027)]);
  });
}
