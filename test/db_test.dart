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
}
