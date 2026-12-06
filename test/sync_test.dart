// Import and sync on the laptop: in-memory drift, and a mock of the Kotlin channel for syncSms.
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
      expect((item.source, item.sender, item.body), ('notif', 'com.nayapay.app', 'Payment sent\nRs 500 sent to a friend'));
      expect((calls.lastWhere((c) => c.method == 'ackNotifs').arguments as Map)['count'], 2);
      expect((calls.firstWhere((c) => c.method == 'readSms').arguments as Map)['senders'], isNot(contains('com.nayapay.app')));
      expect((await d.select(d.wallets).get()).map((w) => w.name), contains('NayaPay'));

      // The ack never reached Android (a crash): the same lines come back and add nothing.
      expect((await sync()).review, 0);
      expect(await d.select(d.reviewItems).get(), hasLength(1));

      // Retry all keeps the source: it is half of the item's unique key.
      await retryReview(d);
      expect((await d.select(d.reviewItems).get()).single.source, 'notif');
    });

    test('overlapping calls share one run', () async {
      final a = syncSms(d, askHistory: () async => false, askSenders: noPrompt);
      final b = syncSms(d, askHistory: () async => fail('second run'), askSenders: noPrompt);
      expect(identical(a, b), isTrue);
      await a;
    });
  });
}
