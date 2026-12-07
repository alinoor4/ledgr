// Runs the whole corpus through parse(), prints the parse rate per provider (these numbers go in
// the report), and fails below 95%, or when an ignored message becomes a transaction, or when a
// 'review' case gets parsed.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/parser.dart';

import 'corpus.dart';

void main() {
  test('every corpus case gives its expected result', () {
    final ok = <String, int>{};
    final total = <String, int>{};
    final failures = <String>[];
    var falsePositives = 0; // an ignore or review case that came out as a transaction
    var reviewParsed = 0;

    for (final c in corpus) {
      final p = providerFor(c.sender);
      if (p == null) {
        failures.add('unknown sender ${c.sender}');
        continue;
      }
      final r = parse(p, c.body);
      if (c.kind == 'review') {
        if (r != null) reviewParsed++;
        continue; // not counted in the rate: it is meant to stay unparsed
      }
      total[p.key] = (total[p.key] ?? 0) + 1;
      if (c.kind == 'ignore' && r != null && r.kind != 'ignore') falsePositives++;
      final good = c.kind == 'ignore'
          ? r?.kind == 'ignore'
          : r != null &&
                r.kind == c.kind &&
                r.amountMinor == c.amountMinor &&
                r.counterparty == c.counterparty &&
                r.balanceMinor == c.balanceMinor &&
                r.at?.toString().substring(0, 16) == c.at;
      if (good) {
        ok[p.key] = (ok[p.key] ?? 0) + 1;
      } else {
        failures.add('${c.kind} expected, got ${r?.kind} ${r?.amountMinor} ${r?.counterparty}: ${c.body}');
      }
    }

    for (final k in total.keys) {
      // ignore: avoid_print
      print(
        '$k: ${ok[k] ?? 0}/${total[k]} parsed as expected (${(100 * (ok[k] ?? 0) / total[k]!).toStringAsFixed(0)}%)',
      );
      expect((ok[k] ?? 0) / total[k]!, greaterThanOrEqualTo(0.95), reason: failures.join('\n'));
    }
    expect(falsePositives, 0, reason: 'an ignored message became a transaction');
    expect(reviewParsed, 0, reason: 'a review case was parsed: a foreign amount would be stored as rupees');
    expect(failures, isEmpty);
  });

  test('a fee is added to the debit, a balance is read, and a foreign amount is not a rupee amount', () {
    final p = Provider(
      't',
      'T',
      ['T'],
      [Template('t.sent', 'debit', r'sent rs (?<amount>[\d,.]+) fee rs (?<fee>[\d.]+) to (?<counterparty>.+?)\.')],
      balance: r'bal rs (?<balance>[\d,.]+)',
    );
    final r = parse(p, 'Sent Rs 1,000 fee Rs 5.50 to Ali Khan. Bal Rs 2,000.25')!;
    expect((r.amountMinor, r.counterparty, r.balanceMinor), (100550, 'Ali Khan', 200025));

    expect(findAmount('You paid Rs. 1,250.50 today'), 125050);
    expect(findAmount('PKR , 5,400.00, MERCHANT'), 540000);
    expect(findAmount('for USD 20.00 at a shop'), isNull);
    expect(mentionsAmount('for USD 20.00 at a shop'), isTrue);
    expect(mentionsAmount('Dear users 5 offers'), isFalse); // "rs" inside a word is not a currency
    expect(mentionsAmount('Your OTP is 123456'), isFalse);
  });

  test('a receipt\'s total beats its first amount; with no total the first amount is used', () {
    const receipt =
        'Your order\nBiryani  Rs. 650\nDelivery  Rs. 100\nSubtotal Rs. 750\n'
        'Total (incl. tax): Rs. 825.50\nAmount paid: PKR 825.50';
    expect(findTotal(receipt), 82550);
    expect(findTotal('Item Rs 40, other Rs 60'), 4000); // no total: the first amount
    expect(findTotal('You paid Rs. 1,250.50 today'), 125050);
    expect(findTotal('Total items: 3, Rs 90'), 9000); // the 3 is not an amount
    expect(findTotal('Total: USD 20'), isNull); // not a rupee amount, so it is not read as one
  });

  test('a JazzCash receipt is keyed on its own date, and one whose date can\'t be read goes to review', () {
    final p = providerFor('com.techlogix.mobilinkcustomer')!;
    final receipt = corpus.firstWhere((c) => c.at != null).body;
    expect(parse(p, receipt)!.ref, startsWith('December 3,2026 at 14:05 Transaction Successful'));
    expect(parse(p, corpus.firstWhere((c) => c.body.startsWith('RAAST')).body)!.ref, isNull);
    expect(parse(p, receipt.replaceFirst('December', 'Decembre')), isNull);
  });

  test('a Meezan message with a TID has its date and TID as reference, and one without has none', () {
    final p = providerFor('8079')!;
    for (final c in corpus.where((c) => c.sender == '8079' && (c.kind == 'debit' || c.kind == 'credit'))) {
      expect(parse(p, c.body)!.ref != null, c.body.contains('TID:'), reason: c.body);
    }
    const sent =
        'PKR 750.00 sent to Z.ABBAS PK12DEMOxx345 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203.';
    expect(parse(p, sent)!.ref, '04-Nov-2026 at 14:07 TID:481203');
  });
}
