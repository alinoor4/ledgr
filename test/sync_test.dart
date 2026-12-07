// Import and sync on the laptop: in-memory drift, and a mock of the Kotlin channel for syncSms.
import 'dart:io';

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
      expect(wallets.last.provider, 'mashreq');

      final rows = await d.watchTx().first;
      final careem = rows.firstWhere((r) => r.tx.direction == 'debit');
      expect((careem.tx.amountMinor, careem.tx.counterparty, careem.category.name), (35000, 'Careem', 'Transport'));
      expect((careem.tx.source, careem.tx.rawText, careem.tx.occurredAt), ('sms', _careem, _noon));
      expect(rows.firstWhere((r) => r.tx.direction == 'credit').category.name, 'Income');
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
        _sms(1, 'JazzCash', 'Rs 100 sent to a friend', t),
        _push(jazz, 1, 'Rs 100 sent to a friend', t),
      ]);
      expect((await d.select(d.reviewItems).get()).map((i) => i.source), ['sms']);

      await d.delete(d.reviewItems).go();
      await importMessages(d, [
        _push(jazz, 2, 'Rs 100 sent to a friend', t),
        _sms(2, 'JazzCash', 'Rs 100 sent to a friend', t),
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

    test('the screen reader is handed exactly the wallet apps the listener reads', () {
      final xml = File('android/app/src/main/res/xml/screen_reader.xml').readAsStringSync();
      final apps = RegExp(r'android:packageNames="([^"]+)"').firstMatch(xml)!.group(1)!.split(',');
      expect(apps.toSet(), {for (final p in providers.where((p) => p.channel == 'notif')) ...p.senders});
      final kotlin = File('android/app/src/main/kotlin/pk/edu/comsats/ledgr/ScreenReader.kt').readAsStringSync();
      expect(kotlin, contains('!in NotifListener.WALLET_APPS'));
    });

    test('the screen reader keeps a screen with a success word and an amount, and only that', () {
      final kotlin = File('android/app/src/main/kotlin/pk/edu/comsats/ledgr/ScreenReader.kt').readAsStringSync();
      RegExp pattern(String name) =>
          RegExp(RegExp('$name = Regex\\("""(.+?)"""').firstMatch(kotlin)!.group(1)!, caseSensitive: false);
      final paid = pattern('PAID'), rupees = pattern('RUPEES');
      bool kept(String screen) => paid.hasMatch(screen) && rupees.hasMatch(screen);
      expect(kept('Transfer Successful\nRs. 500\nTo a friend'), isTrue);
      expect(kept('Payment completed\nPKR 1,250.50'), isTrue);
      expect(kept('Available balance\nRs 12,000'), isFalse);
      expect(kept('Payment successful'), isFalse);
      expect(kept('Unsuccessful\nRs. 500'), isFalse); // \b: "unsuccessful" is not a success
      // The amount it compares screens by.
      expect(rupees.firstMatch('Sent successfully\nRs. 1,250.50 to A')!.group(1), '1,250.50');
    });
  });

  // The layouts of the real Dec 7 transfer from JazzCash to NayaPay, with invented values (see test/corpus.dart).
  group('a JazzCash receipt, and money moved between the user\'s own wallets', () {
    const jazz = 'com.techlogix.mobilinkcustomer', naya = 'com.nayapay.app';
    const receipt =
        'December 3,2026 at 14:05\nTransaction Successful\nTransferred via RAAST\nRs. 2,500\n.50\ntransferred to\n'
        'HAMZA TARIQ ALI SHAH\nAccount # PK******************7731\nNayaPay\nView Details';
    const sent =
        'RAAST Payment\nRs. 2500.5 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.';
    const received =
        'Cha-ching!\nRs. 2,500.50 received from Hamza Tariq Ali Shah. Enjoy the freedom of zero hassle banking.';
    final paid = DateTime(2026, 12, 3, 14, 5);
    final seen = paid.add(const Duration(seconds: 9));
    Sms screen(int id, DateTime at) =>
        Sms('screen|$id:${at.millisecondsSinceEpoch}', jazz, receipt, at, source: 'screen');

    test(
      'the same name paid out of JazzCash and into NayaPay is a transfer, whatever order the three come in',
      () async {
        final all = {
          'screen': screen(1, seen),
          'notif': _push(jazz, 1, sent, seen),
          'nayapay': _push(naya, 2, received, paid.add(const Duration(seconds: 16))),
        };
        for (final order in [
          ['screen', 'notif', 'nayapay'],
          ['notif', 'screen', 'nayapay'], // the notification is stored first and the receipt gives it the name
          ['nayapay', 'notif', 'screen'],
        ]) {
          await d.delete(d.transactions).go();
          final r = await importMessages(d, [for (final k in order) all[k]!]);
          expect((r.added, r.confirmed), (2, 1), reason: '$order');
          final rows = await d.watchTx().first;
          expect(rows.map((r) => (r.wallet.name, r.category.name, r.tx.amountMinor)), [
            ('NayaPay', 'Transfers', 250050),
            ('JazzCash', 'Transfers', 250050),
          ], reason: '$order');
          expect(rows.last.tx.counterparty, 'HAMZA TARIQ ALI SHAH', reason: '$order');
          expect(await d.watchTotals(paid, paid.add(const Duration(days: 1))).first, (expense: 0, income: 0));
        }
      },
    );

    test(
      'the name a transfer shows is learned as the user\'s: payments to it before and after are transfers',
      () async {
        const toEasypaisa =
            'December 3,2026 at 13:40\nTransaction Successful\nTransferred to Other Wallet\nRs. 750\n.00\ntransferred to\n'
            'HAMZA TARIQ ALI SHAH\nAccount # *******4410\nTELENOR MICRO FINANCE BANK LIMITED\nView Details';
        Sms out(int id, String to, DateTime at) =>
            _push(naya, id, 'Send it off\nRs. 50 sent to $to. Your wallet is lighter.', at);
        // One batch, so the name is learned midway: the receipt before it is filed again, the payment after it uses it.
        await importMessages(d, [
          Sms('screen|9:1', jazz, toEasypaisa, seen, source: 'screen'), // to a wallet LEDGR doesn't read: no pair
          screen(1, seen),
          _push(naya, 2, received, paid.add(const Duration(seconds: 16))),
          out(3, 'Hamza Tariq Ali Shah', paid.add(const Duration(hours: 2))),
          out(4, 'Bilal Ahmed', paid.add(const Duration(hours: 2))),
        ]);
        final rows = await d.watchTx().first;
        expect(rows.map((r) => (r.tx.counterparty, r.category.name)), [
          ('Bilal Ahmed', 'Other'), // newest first
          ('Hamza Tariq Ali Shah', 'Transfers'),
          ('Hamza Tariq Ali Shah', 'Transfers'), // the pair
          ('HAMZA TARIQ ALI SHAH', 'Transfers'),
          ('HAMZA TARIQ ALI SHAH', 'Transfers'), // the Easypaisa receipt, 13:40
        ]);
        expect((await d.select(d.merchantCategories).get()).map((m) => m.merchant), ['hamza tariq ali shah']);
      },
    );

    test('a receipt opened again adds nothing, and an old one finds the payment its notification stored', () async {
      final later = DateTime(2026, 12, 10, 18);
      expect((await importMessages(d, [screen(1, seen)])).added, 1);
      expect((await importMessages(d, [screen(2, later)])).added, 0);
      expect((await d.select(d.transactions).getSingle()).occurredAt, paid); // the receipt's date, not when it was read

      await d.delete(d.transactions).go();
      await importMessages(d, [_push(jazz, 1, sent, seen)]);
      final old = await importMessages(d, [screen(3, later)]);
      expect((old.added, old.confirmed), (0, 1));
      expect((await d.select(d.transactions).getSingle()).counterparty, 'HAMZA TARIQ ALI SHAH');
    });

    test(
      'JazzCash\'s notification inbox on screen is no new payment: review, or dropped as its newest stored',
      () async {
        // The inbox's layout (seen Dec 7): the notifications' own words, newest first, with how long ago.
        const inbox =
            'Transactions\nPayment SENT\n2 new\n3rd December\n'
            'Rs. 2500.5 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.\n5m ago\n'
            'Rs. 300 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.\n2 days ago';
        Sms list(int id, DateTime at) =>
            Sms('screen|$id:${at.millisecondsSinceEpoch}', jazz, inbox, at, source: 'screen');
        expect((await importMessages(d, [list(1, paid.add(const Duration(hours: 1)))])).review, 1);
        expect(await d.select(d.transactions).get(), isEmpty);

        await importMessages(d, [_push(jazz, 1, sent, seen)]);
        final r = await importMessages(d, [list(2, paid.add(const Duration(minutes: 5)))]);
        expect((r.added, r.review, r.confirmed), (0, 0, 1));
      },
    );

    test('money out to one name and in from another, or out and back in one wallet, is not a transfer', () async {
      await importMessages(d, [
        screen(1, seen),
        _push(naya, 2, received.replaceFirst('Hamza Tariq Ali Shah', 'Bilal Ahmed'), seen),
        _sms(
          3,
          '8079',
          'PKR 750.00 sent to Z.ABBAS PK12DEMOxx345 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203.',
          seen,
        ),
        _sms(
          4,
          '8079',
          'PKR 750.00 received from Z.ABBAS AC# PK12DEMOxx345 as RAAST payment to your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:09 TID:481205.',
          seen,
        ),
      ]);
      expect(
        (await d.watchTx().first).map((r) => r.category.name),
        unorderedEquals(['Other', 'Income', 'Other', 'Income']),
      );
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
      expect(read['senders'], ['8025', '8079', 'JazzCash']);
      final known = (calls.firstWhere((c) => c.method == 'newSenders').arguments as Map)['known'] as List;
      expect(known, containsAll(['8025', '8079', 'JazzCash', 'Jazz', 'JAZZ OFFER', '7220']));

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
      expect(read['senders'], ['8025', '8079', 'JazzCash', '0300111'], reason: 'an ignored sender is never read');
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
        await importMessages(d, [Sms('9:1700000000000', 'JazzCash', 'Rs 100 sent to a friend', DateTime(2026))]);

        expect((await d.select(d.wallets).get()).where((w) => w.name == 'JazzCash'), hasLength(1));
        expect((await d.select(d.reviewItems).get()).map((i) => i.source), unorderedEquals(['notif', 'sms']));
        final read = calls.firstWhere((c) => c.method == 'readSms').arguments as Map;
        expect(read['senders'], ['8025', '8079', 'JazzCash']);
      },
    );

    test('a queued NayaPay screen arrives as a screen read and takes its notification\'s place', () async {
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
