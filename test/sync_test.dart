// Import and sync on the laptop: in-memory drift, and a mock of the Kotlin channel for syncSms.
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/parser.dart';
import 'package:ledgr/sync.dart';

const _received = 'Dear Customer, PKR 1500.00 was received in ********4821 on 12-NOV-2026 10:15:33. Trx Ref QK4821M7Z';
const _careem =
    'Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for PKR 350.00 at Careem, Karachi,PAKISTAN on 11-OCT-2026 01:30 PM.';
const _usd =
    'Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for USD 5.00 at Midjourney Inc, San Francisco CA,UNITED STATES on 14-AUG-2026 03:20 PM.';
const _promo = 'JazzCash account abhi open karein aur Rs.500 hasil karein! Rs.200 foran + Rs.300, 7 din tuk.';

final _noon = DateTime(2026, 12, 5, 12);

Sms _sms(int id, String sender, String body, [DateTime? at]) {
  final d = at ?? _noon;
  return Sms('$id:${d.millisecondsSinceEpoch}', sender, body, d);
}

/// A notification from the app [package], as the drain hands it over.
Sms _push(String package, int id, String body, DateTime at) =>
    Sms('k$id|$package:${at.millisecondsSinceEpoch}', package, body, at, source: 'notif');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase d;
  setUp(() => d = AppDatabase(NativeDatabase.memory()));
  tearDown(() => d.close());

  group('importMessages', () {
    test('the same SMS twice is one transaction', () async {
      final m = _sms(1, '8025', _received);
      final first = await importMessages(d, [m]);
      final second = await importMessages(d, [m]);
      expect((first.added, second.added), (1, 0));
      expect(await d.select(d.transactions).get(), hasLength(1));
    });

    test('one payment texted twice is one row; a reversal, another TID and a message without a TID stay', () async {
      const sent =
          'PKR 750.00 sent to Z.ABBAS PK12DEMOxx345 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203.';
      // Same minute as the payment, so only the direction tells the two keys apart.
      const reversed =
          'PKR 750.00 is reversed into your A/C xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203';
      const alert =
          'PKR 1,500.00 has been debited at 13:20 on 02-Sep-2026, If you have not done this transaction, please inform us at 021111000111';
      final t = DateTime(2026, 11, 4, 14, 7);
      await importMessages(d, [
        _sms(1, '8079', sent, t),
        _sms(2, '8079', sent, t.add(const Duration(minutes: 4))), // the bank's repeat
        _sms(3, '8079', reversed, t.add(const Duration(seconds: 72))),
        _sms(4, '8079', sent.replaceFirst('481203', '481204'), t.add(const Duration(minutes: 1))),
        _sms(5, '8079', alert, t), // no TID: two of these are two payments
        _sms(6, '8079', alert, t.add(const Duration(minutes: 1))),
      ]);
      final rows = await d.select(d.transactions).get();
      expect((rows.length, rows.where((x) => x.direction == 'credit').length), (5, 1));
    });

    test('a provider\'s wallet appears with its first message, and the row carries what was read', () async {
      await importMessages(d, [_sms(1, '8025', _received), _sms(2, '8025', _careem)]);
      final wallets = await d.select(d.wallets).get();
      expect(wallets.map((w) => w.name), ['Cash', 'Mashreq NEO']);
      // made whole, as the wallet form would: its kind and that kind's icon
      expect((wallets.last.provider, wallets.last.type, wallets.last.icon), ('mashreq', 'bank', 'account_balance'));
      expect(wallets.last.provider, 'mashreq');

      final rows = await d.watchTx().first;
      final careem = rows.firstWhere((r) => r.tx.direction == 'debit');
      expect((careem.tx.amountMinor, careem.tx.counterparty, careem.category.name), (35000, 'Careem', 'Transport'));
      expect((careem.tx.source, careem.tx.rawText, careem.tx.occurredAt), ('sms', _careem, _noon));
      expect(rows.firstWhere((r) => r.tx.direction == 'credit').category.name, 'Miscellaneous');
    });

    test('promos are dropped, a dollar spend waits in review, and nothing is stored twice', () async {
      final r = await importMessages(d, [
        _sms(1, 'JazzCash', _promo),
        _sms(2, '8025', 'Your OTP is 123456'),
        _sms(3, '8025', _usd),
        _sms(3, '8025', _usd),
      ]);
      expect((r.added, r.review), (0, 1));
      expect(await d.select(d.transactions).get(), isEmpty);
      expect(await d.select(d.reviewItems).get(), hasLength(1));
      // The dollar spend creates Mashreq's wallet; the ignored JazzCash promo must not create JazzCash's.
      expect((await d.select(d.wallets).get()).map((w) => w.name), ['Cash', 'Mashreq NEO']);
    });

    test('a text from a sender the user approved waits in review', () async {
      final r = await importMessages(d, [_sms(1, '+923001234567', 'Rs 500 transferred')]);
      expect((r.added, r.review), (0, 1));
    });

    test('the cursor is saved with the import', () async {
      await importMessages(d, [], cursorTo: DateTime.fromMillisecondsSinceEpoch(1700000000000));
      final row = await (d.select(d.settings)..where((s) => s.key.equals('smsCursor'))).getSingle();
      expect(row.value, '1700000000000');
    });

    test('the newest balance a message quotes wins, whatever order the messages arrive in', () async {
      providers.add(
        Provider(
          'testpay',
          'TestPay',
          ['TEST'],
          [Template('t.in', 'credit', r'got rs (?<amount>[\d,.]+)')],
          balance: r'bal rs (?<balance>[\d,.]+)',
        ),
      );
      addTearDown(() => providers.removeWhere((p) => p.key == 'testpay'));
      await importMessages(d, [
        _sms(2, 'TEST', 'Got Rs 10. Bal Rs 300.00', DateTime(2026, 12, 5, 13)),
        _sms(1, 'TEST', 'Got Rs 20. Bal Rs 100.00', DateTime(2026, 12, 5, 11)),
      ]);
      final w = (await d.select(d.wallets).get()).firstWhere((w) => w.provider == 'testpay');
      expect((w.lastBalanceMinor, w.lastBalanceAt), (30000, DateTime(2026, 12, 5, 13)));

      // A text whose payment the user already saved from a notification is dropped, and its balance still counts.
      final saved = DateTime(2026, 12, 5, 14);
      await d
          .into(d.transactions)
          .insert(
            TransactionsCompanion.insert(
              walletId: w.id,
              direction: 'credit',
              amountMinor: 5000,
              categoryId: (await d.select(d.categories).get()).first.id,
              occurredAt: saved,
              source: 'notif',
            ),
          );
      final later = saved.add(const Duration(minutes: 1));
      final r = await importMessages(d, [_sms(3, 'TEST', 'Got Rs 50. Bal Rs 350.00', later)]);
      expect((r.added, r.confirmed), (0, 1));
      expect((await (d.select(d.wallets)..where((x) => x.id.equals(w.id))).getSingle()).lastBalanceMinor, 35000);
    });
  });

  test('retryReview turns the items that now parse into transactions and keeps the rest', () async {
    Future<void> queue(String ref, String body) => d
        .into(d.reviewItems)
        .insert(
          ReviewItemsCompanion.insert(source: 'sms', sourceRef: ref, sender: '8025', body: body, receivedAt: _noon),
        );
    await queue('1:1', _received);
    await queue('2:2', _usd);
    final r = await retryReview(d);
    expect((r.added, r.review), (1, 1));
    expect(await d.select(d.transactions).get(), hasLength(1));
    expect((await d.select(d.reviewItems).get()).single.sourceRef, '2:2');
  });

  group('a text and a notification about the same payment', () {
    const sent =
        'PKR 750.00 sent to Z.ABBAS PK12DEMOxx345 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203.';
    const meezan = 'com.ofss.tx.meezan';
    final t = DateTime(2026, 11, 4, 14, 7);
    DateTime at(int minutes) => t.add(Duration(minutes: minutes));

    test('a notification for a payment its text already reported adds nothing', () async {
      await importMessages(d, [_sms(1, '8079', sent, t)]);
      final r = await importMessages(d, [_push(meezan, 1, 'PKR 750.00 sent to Z.ABBAS', at(-1))]);
      expect((r.added, r.review, r.confirmed), (0, 0, 1));
      expect(await d.select(d.transactions).get(), hasLength(1));
      expect(await d.select(d.reviewItems).get(), isEmpty);
      expect((await d.select(d.wallets).get()).where((w) => w.provider == 'meezan'), hasLength(1));
    });

    test('a text that arrives after its notification takes the notification\'s place', () async {
      expect((await importMessages(d, [_push(meezan, 1, 'PKR 750.00 sent to Z.ABBAS', t)])).review, 1);
      final r = await importMessages(d, [_sms(1, '8079', sent, at(2))]);
      expect((r.added, r.confirmed), (1, 1));
      expect(await d.select(d.reviewItems).get(), isEmpty);
      expect(await d.select(d.transactions).get(), hasLength(1));
    });

    test('another amount, direction, wallet or time is another payment', () async {
      await importMessages(d, [_sms(1, '8079', sent, t)]);
      final r = await importMessages(d, [
        _push(meezan, 1, 'PKR 751.00 sent to Z.ABBAS', t),
        _push(meezan, 2, 'PKR 750.00 received from Z.ABBAS', t),
        _push(meezan, 3, 'PKR 750.00 sent to Z.ABBAS', at(11)),
        _push('com.mashreq.pakistan', 4, 'PKR 750.00 sent to Z.ABBAS', t),
      ]);
      expect((r.review, r.confirmed), (4, 0));
    });

    test('a text retires one notification, so two identical payments stay two', () async {
      await importMessages(d, [
        _push(meezan, 1, 'PKR 750.00 sent to Z.ABBAS', t),
        _push(meezan, 2, 'PKR 750.00 sent to Z.ABBAS', at(1)),
      ]);
      await importMessages(d, [_sms(1, '8079', sent, t)]);
      expect(await d.select(d.reviewItems).get(), hasLength(1));
      await importMessages(d, [_sms(2, '8079', sent.replaceFirst('481203', '481204'), at(1))]);
      expect(await d.select(d.reviewItems).get(), isEmpty);
      expect(await d.select(d.transactions).get(), hasLength(2));
    });

    test('a text and a notification that both wait in review are kept once, whichever came first', () async {
      const jazz = 'com.techlogix.mobilinkcustomer';
      await importMessages(d, [
        _sms(1, '8558', 'Rs 100 sent to a friend', t),
        _push(jazz, 1, 'Rs 100 sent to a friend', t),
      ]);
      expect((await d.select(d.reviewItems).get()).map((i) => i.source), ['sms']);

      await d.delete(d.reviewItems).go();
      await importMessages(d, [
        _push(jazz, 2, 'Rs 100 sent to a friend', t),
        _sms(2, '8558', 'Rs 100 sent to a friend', t),
      ]);
      expect((await d.select(d.reviewItems).get()).map((i) => i.source), ['sms']);
    });

    test('Retry all keeps the pair as one, whichever order the items come back in', () async {
      Future<void> queue(String source, String ref, String sender, DateTime at) => d
          .into(d.reviewItems)
          .insert(
            ReviewItemsCompanion.insert(
              source: source,
              sourceRef: ref,
              sender: sender,
              body: 'PKR 750.00 sent to Z.ABBAS',
              receivedAt: at,
            ),
          );
      for (final notifFirst in [true, false]) {
        await d.delete(d.reviewItems).go();
        // Retry all takes the items out first and puts them back in id order, so the first to come back finds no twin.
        final items = [() => queue('notif', 'k1', meezan, t), () => queue('sms', '1:1', '8079', t)];
        for (final add in notifFirst ? items : items.reversed) {
          await add();
        }
        final r = await retryReview(d);
        expect(r.confirmed, 1, reason: 'notification first: $notifFirst');
        expect((await d.select(d.reviewItems).get()).map((i) => i.source), [
          'sms',
        ], reason: 'notification first: $notifFirst');
      }
    });

    test('an unread screen outranks unread texts and notifications; a read text beats it either way round', () async {
      Sms screen(int id, DateTime at) =>
          Sms('screen|$id:$id', meezan, 'Payment Successful\nPKR 750.00\nZ.ABBAS', at, source: 'screen');
      Future<void> waiting(String source, String ref, String sender, String body) => d
          .into(d.reviewItems)
          .insert(
            ReviewItemsCompanion.insert(source: source, sourceRef: ref, sender: sender, body: body, receivedAt: t),
          );
      // A text and a notification wait in review side by side (put there directly), then the screen comes: it retires
      // one of each.
      await waiting('sms', '1:1', '8079', 'PKR 750.00 sent to Z.ABBAS');
      await waiting('notif', 'k1', meezan, 'PKR 750.00 sent');
      final r = await importMessages(d, [screen(1, at(1))]);
      expect((r.review, r.confirmed), (1, 2));
      expect((await d.select(d.reviewItems).get()).map((i) => i.source), ['screen']);

      // An unread notification after the screen adds nothing.
      final push = await importMessages(d, [_push(meezan, 2, 'PKR 750.00 sent', at(2))]);
      expect((push.review, push.confirmed), (0, 1));

      // A text a template reads after the screen goes into the ledger and retires the screen: no screen has a
      // template, so this is how the payment gets recorded without the user.
      final text = await importMessages(d, [_sms(2, '8079', sent, at(1))]);
      expect((text.added, text.confirmed), (1, 1));
      expect(await d.select(d.reviewItems).get(), isEmpty);

      // And a screen after that text is already in the ledger: it adds nothing.
      final late = await importMessages(d, [screen(3, at(3))]);
      expect((late.review, late.confirmed), (0, 1));
      expect((await d.select(d.transactions).get()).map((x) => x.source), ['sms']);
    });

    test('the listener drops a one-time code, and keeps a payment that only mentions OTP', () {
      final kotlin = File('android/app/src/main/kotlin/pk/edu/comsats/ledgr/NotifListener.kt').readAsStringSync();
      final code = RegExp(
        RegExp(r'ONE_TIME_CODE = Regex\("""(.+?)"""').firstMatch(kotlin)!.group(1)!,
        caseSensitive: false,
      );
      for (final s in [
        'Your OTP is 482913. Do not share it.',
        'OTP: 4829',
        '482913 is your one-time password',
        'The OTP is 123456 for PKR 5,000 at Daraz',
        'Your Visa transaction OTP is 123456 for PKR 750',
        'Your verification code: 4829',
      ]) {
        expect(code.hasMatch(s), isTrue, reason: 'should drop: $s');
      }
      for (final s in [
        'Rs 1500 sent to A. Never share your OTP or MPIN with anyone.',
        'Never share your OTP with anyone. Rs 1500 sent to A',
        'One-time charge of Rs 500 on your card',
        'Payment of Rs 2,500 received. OTP is never asked by us.',
        'Your balance is 15000. Never share your OTP.',
      ]) {
        expect(code.hasMatch(s), isFalse, reason: 'should keep: $s');
      }
    });

    test('every notification provider\'s package is on the Kotlin listener\'s allow-list', () {
      final kotlin = File('android/app/src/main/kotlin/pk/edu/comsats/ledgr/NotifListener.kt').readAsStringSync();
      for (final p in providers.where((p) => p.channel == 'notif')) {
        for (final package in p.senders) {
          expect(kotlin, contains('"$package"'), reason: '$package would never reach the queue');
        }
      }
    });
  });

  // Meezan's texts and NayaPay's notifications name the other side, so a transfer between those two pairs; JazzCash's
  // notification names no one. Layouts of real messages, invented values (see test/corpus.dart).
  group('money moved between the user\'s own wallets', () {
    const jazz = 'com.techlogix.mobilinkcustomer', naya = 'com.nayapay.app';
    const sent =
        'RAAST Payment\nRs. 2500.5 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.';
    const received =
        'Cha-ching!\nRs. 2,500.50 received from Hamza Tariq Ali Shah. Enjoy the freedom of zero hassle banking.';
    final paid = DateTime(2026, 12, 3, 14, 5);
    final seen = paid.add(const Duration(seconds: 9));
    // Meezan's text of a Raast payment out. Its ref is the date plus the TID, so each payment gets a TID of its own.
    Sms meezanOut(int id, String rupees, String to, int tid) => _sms(
      id,
      '8079',
      'PKR $rupees sent to $to PK47NAYA0000001234567890 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR '
          'on 03-Dec-2026 at 14:05 TID:$tid.',
      seen,
    );

    test('the same name paid out of one wallet and into another is a transfer, in either order', () async {
      final out = meezanOut(1, '2,500.50', 'HAMZA TARIQ ALI SHAH', 481207);
      final into = _push(naya, 2, received, paid.add(const Duration(seconds: 16)));
      for (final (first, order) in [
        ('the text', [out, into]),
        ('the notification', [into, out]),
      ]) {
        await d.delete(d.transactions).go();
        await d.delete(d.merchantCategories).go(); // so this order pairs again, not just finds the name learned
        expect((await importMessages(d, order)).added, 2, reason: '$first first');
        final rows = await d.watchTx().first;
        expect(rows.map((r) => (r.wallet.name, r.category.name, r.tx.amountMinor)), [
          ('NayaPay', 'Transfers', 250050),
          ('Meezan', 'Transfers', 250050),
        ], reason: '$first first');
        expect(await d.watchTotals(paid, paid.add(const Duration(days: 1))).first, (expense: 0, income: 0));
      }
    });

    test(
      'the name a transfer shows is learned as the user\'s: payments to it before and after are transfers',
      () async {
        Sms out(int id, String to, DateTime at) =>
            _push(naya, id, 'Send it off\nRs. 50 sent to $to. Your wallet is lighter.', at);
        // One batch, so the name is learned midway: the payment before it is filed again, the payment after it uses it.
        await importMessages(d, [
          out(1, 'Hamza Tariq Ali Shah', DateTime(2026, 12, 3, 13, 40)), // to a wallet LEDGR doesn't read: no pair
          meezanOut(2, '2,500.50', 'HAMZA TARIQ ALI SHAH', 481207),
          _push(naya, 3, received, paid.add(const Duration(seconds: 16))),
          out(4, 'Hamza Tariq Ali Shah', paid.add(const Duration(hours: 2))),
          out(5, 'Bilal Ahmed', paid.add(const Duration(hours: 2))),
        ]);
        final rows = await d.watchTx().first;
        expect(rows.map((r) => (r.tx.counterparty, r.category.name)), [
          ('Bilal Ahmed', 'Other'), // newest first
          ('Hamza Tariq Ali Shah', 'Transfers'),
          ('Hamza Tariq Ali Shah', 'Transfers'), // the pair
          ('HAMZA TARIQ ALI SHAH', 'Transfers'),
          ('Hamza Tariq Ali Shah', 'Transfers'), // 13:40, before the name was known
        ]);
        expect((await d.select(d.merchantCategories).get()).map((m) => m.merchant), ['hamza tariq ali shah']);
      },
    );

    test('JazzCash\'s inbox, queued as a screen before Dec 8, is no new payment, not even on Retry all', () async {
      // The inbox's layout (seen Dec 7): the notifications' own words, newest first, with how long ago.
      const inbox =
          'Transactions\nPayment SENT\n2 new\n3rd December\n'
          'Rs. 2500.5 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.\n5m ago\n'
          'Rs. 300 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.\n2 days ago';
      Sms list(int id, DateTime at) =>
          Sms('screen|$id:${at.millisecondsSinceEpoch}', jazz, inbox, at, source: 'screen');
      expect((await importMessages(d, [list(1, paid.add(const Duration(hours: 1)))])).review, 1);
      expect((await retryReview(d)).review, 1);
      expect(await d.select(d.transactions).get(), isEmpty);

      // Within 10 minutes of the payment its notification stored, it is dropped as that payment.
      await importMessages(d, [_push(jazz, 1, sent, seen)]);
      final r = await importMessages(d, [list(2, paid.add(const Duration(minutes: 5)))]);
      expect((r.added, r.review, r.confirmed), (0, 0, 1));
    });

    test('a leg with no name, another name, or out and back in one wallet is not a transfer', () async {
      await importMessages(d, [
        _push(jazz, 1, sent, seen), // JazzCash names no one, so its leg can't pair with NayaPay's
        _push(naya, 2, received, seen),
        meezanOut(3, '300.00', 'HAMZA TARIQ ALI SHAH', 481208), // out to one name, in from another
        _push(
          naya,
          4,
          'Cha-ching!\nRs. 300 received from Bilal Ahmed. Enjoy the freedom of zero hassle banking.',
          seen,
        ),
        _sms(
          5,
          '8079',
          'PKR 750.00 sent to Z.ABBAS PK12DEMOxx345 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203.',
          seen,
        ),
        _sms(
          6,
          '8079',
          'PKR 750.00 received from Z.ABBAS AC# PK12DEMOxx345 as RAAST payment to your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:09 TID:481205.',
          seen,
        ),
      ]);
      expect(
        (await d.watchTx().first).map((r) => r.category.name),
        unorderedEquals(['Other', 'Miscellaneous', 'Other', 'Miscellaneous', 'Other', 'Miscellaneous']),
      );
      expect(await d.select(d.merchantCategories).get(), isEmpty);
      expect(pairTransfers(await d.watchTx().first).map((i) => i.$2), everyElement(isNull)); // six rows shown
    });

    test('a transfer typed in is two linked rows in Transfers, edited and deleted as one', () async {
      final bank = await d.into(d.wallets).insert(WalletsCompanion.insert(name: 'NayaPay'));
      await saveTransfer(d, fromId: 1, toId: bank, minor: 50000, at: seen);
      final rows = await d.watchTx().first;
      expect(rows.map((r) => (r.wallet.name, r.tx.direction, r.category.name, r.tx.counterparty)), [
        ('NayaPay', 'credit', 'Transfers', 'Cash'), // each named after the other wallet
        ('Cash', 'debit', 'Transfers', 'NayaPay'),
      ]);
      expect((await transferPeer(d, rows.last.tx))?.id, rows.first.tx.id);
      expect(await d.watchTotals(paid, paid.add(const Duration(days: 1))).first, (expense: 0, income: 0));
      expect((await d.watchBalances().first).first.balance, -50000); // Cash: a transfer does move money

      await saveTransfer(d, fromId: 1, toId: bank, minor: 45000, at: seen, row: rows.first.tx); // opened on the credit
      expect((await d.select(d.transactions).get()).map((t) => t.amountMinor), [45000, 45000]);
      await deleteTransfer(d, rows.last.tx);
      expect(await d.select(d.transactions).get(), isEmpty);
    });

    test(
      'a text made a transfer keeps its message and gains the other leg; deleting the transfer files it back',
      () async {
        await importMessages(d, [meezanOut(1, '2,500.50', 'HAMZA TARIQ ALI SHAH', 481207)]);
        final text = (await d.select(d.transactions).get()).single;
        await saveTransfer(d, fromId: text.walletId, toId: 1, minor: text.amountMinor, at: text.occurredAt, row: text);
        final rows = await d.watchTx().first;
        expect(rows.map((r) => (r.wallet.name, r.category.name)), [('Cash', 'Transfers'), ('Meezan', 'Transfers')]);
        final kept = rows.last.tx;
        expect(
          (kept.source, kept.sourceRef, kept.counterparty, kept.rawText),
          (text.source, text.sourceRef, text.counterparty, text.rawText),
        );
        expect((rows.first.tx.source, rows.first.tx.sourceRef), ('transfer', 'peer:${text.id}'));

        await deleteTransfer(d, kept);
        expect((await d.watchTx().first).map((r) => (r.wallet.name, r.category.name)), [('Meezan', 'Other')]);
      },
    );

    test('made a transfer to a wallet whose own message has the other side, a payment takes that row', () async {
      await importMessages(d, [_push(jazz, 1, sent, seen), _push(naya, 2, received, seen)]);
      final out = (await d.select(d.transactions).get()).firstWhere((t) => t.direction == 'debit');
      final into = (await d.select(d.transactions).get()).firstWhere((t) => t.direction == 'credit');
      await saveTransfer(d, fromId: out.walletId, toId: into.walletId, minor: out.amountMinor, at: seen, row: out);
      final rows = await d.watchTx().first;
      expect(rows.map((r) => (r.category.name, r.tx.sourceRef)), [
        ('Transfers', into.sourceRef), // no third row, and neither message row is linked by its ref
        ('Transfers', out.sourceRef),
      ]);
      expect((await transferPeer(d, out))?.id, into.id); // the rule that filed them pairs them again
      expect(pairTransfers(rows).single.$2, isNotNull); // so Records shows one transfer
    });

    test('Records shows each transfer once: linked, or two messages\' rows the rule pairs', () async {
      await importMessages(d, [
        meezanOut(1, '2,500.50', 'HAMZA TARIQ ALI SHAH', 481207), // these two pair by the name
        _push(naya, 2, received, paid.add(const Duration(seconds: 16))),
        _push(naya, 3, 'Send it off\nRs. 50 sent to Bilal Ahmed. Your wallet is lighter.', paid), // no transfer
      ]);
      final bank = (await d.select(d.wallets).get()).firstWhere((w) => w.name == 'NayaPay').id;
      await saveTransfer(d, fromId: 1, toId: bank, minor: 5000, at: paid); // typed in: the payment's amount and time
      final items = pairTransfers(await d.watchTx().first);
      expect(
        items.map((i) => (i.$1.wallet.name, i.$1.category.name, i.$2?.wallet.name)),
        unorderedEquals([
          ('NayaPay', 'Transfers', 'Meezan'),
          ('NayaPay', 'Transfers', 'Cash'),
          ('NayaPay', 'Other', null),
        ]),
      );
    });

    test('deleting a transfer the name paired leaves both payments out of Transfers', () async {
      await importMessages(d, [
        meezanOut(1, '2,500.50', 'HAMZA TARIQ ALI SHAH', 481207),
        _push(naya, 2, received, paid.add(const Duration(seconds: 16))),
      ]);
      await deleteTransfer(d, (await d.select(d.transactions).get()).first);
      expect((await d.watchTx().first).map((r) => r.category.name), [
        'Miscellaneous',
        'Other',
      ]); // not Transfers by the name
      expect(await d.select(d.transactions).get(), hasLength(2));
    });

    test('a text for a transfer the user typed in first adds nothing', () async {
      final meezan = await d
          .into(d.wallets)
          .insert(WalletsCompanion.insert(name: 'Meezan', provider: const Value('meezan')));
      await saveTransfer(d, fromId: meezan, toId: 1, minor: 250050, at: paid);
      final r = await importMessages(d, [meezanOut(1, '2,500.50', 'HAMZA TARIQ ALI SHAH', 481207)]);
      expect((r.added, r.confirmed), (0, 1));
      expect(await d.select(d.transactions).get(), hasLength(2));
    });

    test(
      'deleting a wallet deletes its rows and its transfers whole; a text on the other side stays, filed again',
      () async {
        await d.addWallet('Savings', 'savings', 100000);
        final savings = (await d.select(d.wallets).get()).singleWhere((w) => w.name == 'Savings');
        final food = (await d.select(d.categories).get()).singleWhere((c) => c.name == 'Food').id;
        await d
            .into(d.transactions)
            .insert(
              TransactionsCompanion.insert(
                walletId: savings.id,
                direction: 'debit',
                amountMinor: 2500,
                categoryId: food,
                occurredAt: paid,
                source: 'manual',
              ),
            );
        await saveTransfer(d, fromId: 1, toId: savings.id, minor: 50000, at: paid); // typed in: Cash → Savings
        await importMessages(d, [meezanOut(1, '700.00', 'SOMEONE ELSE', 481300)]); // makes Meezan; money out of it
        final text = (await d.select(d.transactions).get()).singleWhere((t) => t.source == 'sms');
        await saveTransfer(
          d,
          fromId: text.walletId,
          toId: savings.id,
          minor: text.amountMinor,
          at: text.occurredAt,
          row: text,
        );
        await d.into(d.senders).insert(SendersCompanion.insert(address: '0300111', walletId: Value(savings.id)));
        expect(await d.watchTx(walletId: savings.id).first, hasLength(3)); // its own debit and the two transfers in

        await deleteWallet(d, savings);

        expect((await d.select(d.wallets).get()).map((w) => w.name), ['Cash', 'Meezan']);
        // Cash got its 500.00 back, and Meezan's text is a payment again, as its import filed it.
        expect((await d.watchTx().first).map((r) => (r.wallet.name, r.tx.source, r.category.name)), [
          ('Meezan', 'sms', 'Other'),
        ]);
        expect((await d.watchBalances().first).first.balance, 0);
        expect(await d.select(d.senders).get(), isEmpty); // forgotten, not ignored
        expect(pairTransfers(await d.watchTx().first), hasLength(1));
      },
    );

    test('Cash and a wallet a message provider fills are not deleted', () async {
      await importMessages(d, [meezanOut(1, '700.00', 'SOMEONE ELSE', 481300)]);
      for (final w in await d.select(d.wallets).get()) {
        await expectLater(deleteWallet(d, w), throwsStateError, reason: w.name);
      }
      expect(await d.select(d.wallets).get(), hasLength(2));
      expect(await d.select(d.transactions).get(), hasLength(1));
    });
  });

  test('summary says what happened', () {
    expect(Imported().summary, 'Nothing new');
    expect(
      (Imported()
            ..added = 2
            ..review = 1)
          .summary,
      '2 new · 1 to review',
    );
    expect((Imported()..review = 3).summary, '3 to review');
    expect((Imported()..confirmed = 2).summary, '2 cross-checked');
  });

  group('syncSms, with the Kotlin side mocked', () {
    final calls = <MethodCall>[];
    late Object? Function(MethodCall) kotlin;

    setUp(() {
      calls.clear();
      kotlin = (call) => <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ledgr/native'),
        (call) async {
          calls.add(call);
          return kotlin(call);
        },
      );
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ledgr/native'),
        null,
      ),
    );

    Future<List<SenderChoice>> noPrompt(List<String> s) async => fail('asked about $s');

    test('the first run asks about history once, reads only wallet senders and remembers the answer', () async {
      var asked = 0;
      final r = await syncSms(
        d,
        askHistory: () async {
          asked++;
          return false;
        },
        askSenders: noPrompt,
      );
      expect(r.summary, 'Nothing new');
      final read = calls.firstWhere((c) => c.method == 'readSms').arguments as Map;
      expect(read['senders'], ['8025', '8079', '8558']);
      final known = (calls.firstWhere((c) => c.method == 'newSenders').arguments as Map)['known'] as List;
      expect(known, containsAll(['8025', '8079', '8558', 'Jazz', 'JAZZ OFFER', 'JazzCash', '7220']));

      await syncSms(d, askHistory: () async => fail('asked twice'), askSenders: noPrompt);
      expect(asked, 1);
    });

    test('a new sender is asked about once; Track imports its history, Ignore is remembered', () async {
      kotlin = (call) {
        if (call.method == 'newSenders') {
          final known = (call.arguments as Map)['known'] as List;
          return ['0300111', '0300222'].where((a) => !known.contains(a)).toList();
        }
        if (call.method != 'readSms') return <Object?>[]; // the notification queue is empty
        final senders = (call.arguments as Map)['senders'] as List;
        return senders.contains('0300111')
            ? [
                {'id': 5, 'sender': '0300111', 'body': 'Rs 500 transferred', 'date': 1700000000000},
              ]
            : <Object?>[];
      };
      List<String>? shown;
      final r = await syncSms(
        d,
        askHistory: () async => true,
        askSenders: (s) async {
          shown = s;
          return [const SenderChoice('0300111', newWalletName: 'Friend'), const SenderChoice('0300222')];
        },
      );
      expect(shown, ['0300111', '0300222']);
      expect(r.review, 1);
      final answers = {for (final s in await d.select(d.senders).get()) s.address: s.walletId};
      expect(answers['0300222'], isNull);
      final friend = (await d.select(d.wallets).get()).singleWhere((w) => w.name == 'Friend');
      expect(answers['0300111'], friend.id);

      calls.clear();
      await syncSms(d, askHistory: () async => fail('asked twice'), askSenders: noPrompt);
      final read = calls.firstWhere((c) => c.method == 'readSms').arguments as Map;
      expect(read['senders'], ['8025', '8079', '8558', '0300111'], reason: 'an ignored sender is never read');
    });

    test('deleting the wallet a sender was tracked into makes the sender new again, not an ignored one', () async {
      kotlin = (call) {
        if (call.method != 'newSenders') return <Object?>[];
        final known = (call.arguments as Map)['known'] as List;
        return ['0300111'].where((a) => !known.contains(a)).toList();
      };
      await syncSms(
        d,
        askHistory: () async => false,
        askSenders: (s) async => [const SenderChoice('0300111', newWalletName: 'Friend')],
      );
      await deleteWallet(d, (await d.select(d.wallets).get()).singleWhere((w) => w.name == 'Friend'));
      List<String>? asked;
      await syncSms(
        d,
        askHistory: () async => fail('asked twice'),
        askSenders: (s) async {
          asked = s;
          return [SenderChoice(s.single)];
        },
      );
      expect(asked, ['0300111']);
    });

    test('queued wallet notifications are imported with their source, once, and then dropped from the queue', () async {
      final queue = [
        {
          'source': 'notif',
          'package': 'com.nayapay.app',
          'key': '0|com.nayapay.app|7|null|10201',
          'time': 1700000000000,
          'title': 'Payment sent',
          'text': 'Rs 500 sent to a friend',
        },
        <String, Object?>{}, // a queue line that didn't parse
      ];
      kotlin = (call) => call.method == 'readNotifs' ? queue : <Object?>[]; // no new SMS sender: the early return
      Future<Imported> sync() => syncSms(d, askHistory: () async => false, askSenders: noPrompt);

      expect((await sync()).review, 1);
      final item = (await d.select(d.reviewItems).get()).single;
      expect(
        (item.source, item.sender, item.body),
        ('notif', 'com.nayapay.app', 'Payment sent\nRs 500 sent to a friend'),
      );
      expect((calls.lastWhere((c) => c.method == 'ackNotifs').arguments as Map)['count'], 2);
      expect(
        (calls.firstWhere((c) => c.method == 'readSms').arguments as Map)['senders'],
        isNot(contains('com.nayapay.app')),
      );
      expect((await d.select(d.wallets).get()).map((w) => w.name), contains('NayaPay'));

      // The ack never reached Android (a crash): the same lines come back and add nothing.
      expect((await sync()).review, 0);
      expect(await d.select(d.reviewItems).get(), hasLength(1));

      // Retry all keeps the source: it is half of the item's unique key.
      await retryReview(d);
      expect((await d.select(d.reviewItems).get()).single.source, 'notif');
    });

    test(
      'a JazzCash app notification fills the same wallet as a JazzCash SMS, and its package is never read as SMS',
      () async {
        kotlin = (call) => call.method == 'readNotifs'
            ? [
                {
                  'source': 'notif',
                  'package': 'com.techlogix.mobilinkcustomer',
                  'key': '0|com.techlogix.mobilinkcustomer|3|null|10202',
                  'time': 1700000000000,
                  'title': 'Money sent',
                  'text': 'Rs 250 sent to a friend',
                },
              ]
            : <Object?>[];
        await syncSms(d, askHistory: () async => false, askSenders: noPrompt);
        // An SMS from the same wallet that no template reads either: it joins the wallet the notification made.
        await importMessages(d, [Sms('9:1700000000000', '8558', 'Rs 100 sent to a friend', DateTime(2026))]);

        expect((await d.select(d.wallets).get()).where((w) => w.name == 'JazzCash'), hasLength(1));
        expect((await d.select(d.reviewItems).get()).map((i) => i.source), unorderedEquals(['notif', 'sms']));
        final read = calls.firstWhere((c) => c.method == 'readSms').arguments as Map;
        expect(read['senders'], ['8025', '8079', '8558']);
      },
    );

    test('a screen left in the queue from before Dec 8 is not read, and takes its notification\'s place', () async {
      Map<String, Object?> line(String source, String key, String text) => {
        'source': source,
        'package': 'com.nayapay.app',
        'key': key,
        'time': 1700000000000,
        'title': '',
        'text': text,
      };
      kotlin = (call) => call.method == 'readNotifs'
          ? [
              line('notif', '0|com.nayapay.app|7|null|10201', 'Rs 500 sent to a friend'),
              line('screen', 'screen|42', 'Transfer Successful\nRs. 500\nTo a friend'),
            ]
          : <Object?>[];
      // The notification is stored first and then retired, so only what is left is checked.
      expect((await syncSms(d, askHistory: () async => false, askSenders: noPrompt)).confirmed, 1);
      expect((await d.select(d.reviewItems).get()).single.source, 'screen');
    });

    test('overlapping calls share one run', () async {
      final a = syncSms(d, askHistory: () async => false, askSenders: noPrompt);
      final b = syncSms(d, askHistory: () async => fail('second run'), askSenders: noPrompt);
      expect(identical(a, b), isTrue);
      await a;
    });
  });
}
