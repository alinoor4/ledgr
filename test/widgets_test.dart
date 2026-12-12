// The month bar and the small sums behind the cards, on their own: no database.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/db.dart' show Wallet;
import 'package:ledgr/widgets.dart';

void main() {
  testWidgets('the arrows step one month, across a year end', (tester) async {
    DateTime? got;
    Future<void> show(DateTime month) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: MonthBar(month, (m) => got = m))));

    await show(DateTime(2026, 12, 15));
    expect(find.text('December 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    expect(got, DateTime(2027, 1));

    await show(DateTime(2027, 1));
    await tester.tap(find.byTooltip('Previous month'));
    expect(got, DateTime(2026, 12));
  });

  test('the days left in a month, and a month past or still to come', () {
    final dec = DateTime(2026, 12);
    expect(daysLeftLabel(dec, DateTime(2026, 12, 11, 23)), '20 days left');
    expect(daysLeftLabel(dec, DateTime(2026, 12, 30)), '1 day left');
    expect(daysLeftLabel(dec, DateTime(2026, 12, 31, 23, 59)), 'Last day');
    expect(daysLeftLabel(DateTime(2026, 11), DateTime(2026, 12, 1)), 'Month ended');
    expect(daysLeftLabel(DateTime(2027, 1), DateTime(2026, 12, 31)), 'Not started');
    expect(daysLeftLabel(DateTime(2027, 2), DateTime(2027, 2, 1)), '27 days left');
  });

  test('perDay shares what is left over the days left, today included, and averages the days gone', () {
    final dec = DateTime(2026, 12);
    // the 12th: 20 days left counting today, 12 gone
    expect(perDay(dec, DateTime(2026, 12, 12, 18), limit: 310000, spent: 120000), (allowed: 9500, average: 10000));
    expect(perDay(dec, DateTime(2026, 12, 1), limit: 310000, spent: 0), (allowed: 10000, average: 0)); // all 31
    // the last day: whatever is left, for today
    expect(perDay(dec, DateTime(2026, 12, 31, 23), limit: 310000, spent: 300000), (allowed: 10000, average: 9677));
    expect(perDay(dec, DateTime(2026, 12, 12), limit: 100000, spent: 120000), (allowed: null, average: 10000)); // over
    // a month that is over: nothing to allow, the average over its 30 days
    expect(perDay(DateTime(2026, 11), DateTime(2026, 12, 12), limit: 100000, spent: 90000), (
      allowed: null,
      average: 3000,
    ));
    // one ahead: all of it over its 31 days, and no average yet
    expect(perDay(DateTime(2027, 1), DateTime(2026, 12, 12), limit: 310000, spent: 0), (allowed: 10000, average: null));
  });

  test('the net balance leaves out the wallets switched out of it, and those with no balance yet', () {
    ({Wallet wallet, int? balance}) b(int id, int? balance, {bool inNet = true}) =>
        (wallet: Wallet(id: id, name: '$id', openingBalanceMinor: 0, includeInNet: inNet), balance: balance);
    expect(netBalance([b(1, 5000), b(2, -2000), b(3, null)]), 3000); // what a card owes takes away
    expect(netBalance([b(1, 5000), b(2, -2000, inNet: false), b(3, 700, inNet: false)]), 5000);
    expect(netBalance([]), 0);
  });

  test("a credit card's room is its limit less what it owes, or the limit alone with no balance", () {
    expect(creditLeft(5000000, -1250000), 'Rs 37,500.00 available');
    expect(creditLeft(5000000, 20000), 'Rs 50,200.00 available'); // paid in more than it owed
    expect(creditLeft(5000000, -5000000), 'Rs 0.00 available');
    expect(creditLeft(5000000, -5050000), 'Rs 500.00 over the limit');
    expect(creditLeft(5000000, null), 'Limit Rs 50,000.00');
  });
}
