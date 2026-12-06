// A text pasted into LEDGR or shared to it becomes a prefilled add form: read as an SMS when pasted,
// as a receipt when shared from an email.
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart';
import 'package:ledgr/screens/sync.dart';

import 'corpus.dart';

void main() {
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a shared receipt is an expense for its total, with the subject as note and its text not kept', () async {
    final r = await readText(
      'Biryani Rs. 650\nDelivery Rs. 100\nTotal (incl. tax): Rs. 825.50\nWe have received your order',
      subject: 'Your order receipt',
      receipt: true,
    );
    expect(r.say, isNull);
    final d = r.draft!;
    expect((d.amountMinor, d.debit, d.note, d.rawText), (82550, true, 'Your order receipt', null));
  });

  test('a shared text that says refund or credited is income, and one with no rupee amount is refused', () async {
    final refund = await readText('Refund of Rs. 300 has been credited to your card', receipt: true);
    expect((refund.draft!.amountMinor, refund.draft!.debit), (30000, false));

    final none = await readText('See you at 5, bring Rs', receipt: true);
    expect(none.draft, isNull);
    expect(none.say, 'No amount found in that text.');
  });

  test('a pasted SMS keeps its provider reading and its text, and a promo is refused', () async {
    final sms = corpus.firstWhere((c) => c.sender == '8025' && c.kind == 'debit');
    final r = await readText(sms.body);
    expect((r.draft!.amountMinor, r.draft!.counterparty, r.draft!.debit), (sms.amountMinor, sms.counterparty, true));
    expect(r.draft!.rawText, sms.body);

    final promo = corpus.firstWhere((c) => c.kind == 'ignore');
    expect((await readText(promo.body)).draft, isNull);
  });
}
