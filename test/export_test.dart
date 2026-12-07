// What leaves the phone when the user sends it: the CSV and a message's masked layout.
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/export.dart';

void main() {
  test('a CSV field is quoted when it needs it, and a leading = + - @ is defused', () {
    expect(csvField(null), '');
    expect(csvField('plain'), 'plain');
    expect(csvField('a,b'), '"a,b"');
    expect(csvField('say "hi"'), '"say ""hi"""');
    expect(csvField('two\nlines'), '"two\nlines"');
    expect(csvField('=1+1'), "'=1+1");
    expect(csvField('-5'), "'-5");
    expect(csvField('@sum'), "'@sum");
  });

  test('the ledger CSV has a header and a line per transaction, and leaves the bank message out', () async {
    final d = AppDatabase(NativeDatabase.memory());
    addTearDown(d.close);
    final food = (await d.select(d.categories).get()).firstWhere((c) => c.name == 'Food').id;
    await d
        .into(d.transactions)
        .insert(
          TransactionsCompanion.insert(
            walletId: 1,
            direction: 'debit',
            amountMinor: 125050,
            categoryId: food,
            occurredAt: DateTime(2026, 12, 5, 13, 20),
            source: 'sms',
            sourceRef: const Value('1'),
            counterparty: const Value('=Pizza, "Hut"'),
            rawText: const Value('Rs 1,250.50 spent, balance Rs 9,999'),
            note: const Value('lunch'),
          ),
        );

    final csv = ledgerCsv(await d.watchTx().first);
    expect(
      csv,
      'Date,Wallet,Category,Type,Amount,Counterparty,Note,Source\r\n'
      '2026-12-05 13:20,Cash,Food,Expense,1250.50,"\'=Pizza, ""Hut""",lunch,sms\r\n',
    );
    expect(csv, isNot(contains('9,999')));

    final transfers = (await d.select(d.categories).get()).firstWhere((c) => c.name == 'Transfers').id;
    await d.update(d.transactions).write(TransactionsCompanion(categoryId: Value(transfers)));
    expect(ledgerCsv(await d.watchTx().first), contains(',Transfers,Transfer out,1250.50,'));
  });

  test('masking replaces every digit and nothing else', () {
    expect(
      maskDigits('Rs 1,250.50 sent to Ali Khan ac# 0123456789 on 05-Dec-2026, balance Rs 9,999'),
      'Rs N,NNN.NN sent to Ali Khan ac# NNNNNNNNNN on NN-Dec-NNNN, balance Rs N,NNN',
    );
  });
}
