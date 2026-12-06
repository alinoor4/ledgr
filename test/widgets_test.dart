// The month bar on its own: no database, so it runs on the laptop.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/widgets.dart';

void main() {
  testWidgets('the arrows step one month, across a year end', (tester) async {
    DateTime? got;
    Future<void> show(DateTime month) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: MonthBar(month, (m) => got = m))));

    await show(DateTime(2026, 12, 15));
    expect(find.text('December, 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    expect(got, DateTime(2027, 1));

    await show(DateTime(2027, 1));
    await tester.tap(find.byTooltip('Previous month'));
    expect(got, DateTime(2026, 12));
  });
}
