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
  // Invented messages in the shapes Pakistani banks send. Whatever identifies someone goes; amounts and balances stay.
  group('a sample shared for the corpus', () {
    test('keeps amounts and balances, and hides every other number', () {
      expect(
        anonymise(
          'PKR 1,250.50 sent from A/C ****4321 to IBAN PK36SCBL0000001123456702 on 05-Dec-26 12:40. '
          'TID: 829301746. Bal: Rs.9,999.00. Call 042-111-222-333',
        ),
        'PKR 1,250.50 sent from A/C ****NNNN to IBAN PKNNSCBLNNNNNNNNNNNNNNNN on NN-Dec-NN NN:NN. '
        'TID: NNNNNNNNN. Bal: Rs.9,999.00. Call NNN-NNN-NNN-NNN',
      );
      expect(anonymise('CNIC 35202-1234567-1 Rs500'), 'CNIC NNNNN-NNNNNNN-N Rs500');
    });

    test('hides names: the one the parser found, and any after to, from or Dear', () {
      expect(
        anonymise('Rs 500 received from Zara Ahmed. Thank you', names: ['zara ahmed']),
        'Rs 500 received from NAME. Thank you',
      );
      expect(
        anonymise('Dear AHMED RAZA, Rs 200 sent to Bilal Hussain via Raast'),
        'Dear NAME, Rs 200 sent to NAME via Raast',
      );
      // initials, as Meezan and NayaPay write them
      expect(
        anonymise('PKR 750.00 sent to Z.ABBAS PK36MEZN01 as RAAST'),
        'PKR 750.00 sent to NAME PKNNMEZNNN as RAAST',
      );
      expect(anonymise('Rs. 750 received from M. Usman Riaz. Enjoy'), 'Rs. 750 received from NAME. Enjoy');
      expect(anonymise('Mail us at help.desk@bank.com.pk'), 'Mail us at EMAIL');
    });

    test('keeps the banks, wallets and the message\'s own words after to and from', () {
      const s = 'Rs 300 sent from your JazzCash account to Meezan Bank account';
      expect(anonymise(s), s);
    });

    test('hides a sender that is a phone number, and keeps short codes and names', () {
      expect(anonymousSender('+923001234567'), 'PHONE');
      expect(anonymousSender('03001234567'), 'PHONE');
      expect(anonymousSender('8025'), '8025');
      expect(anonymousSender('JazzCash'), 'JazzCash');
    });
  });
}
