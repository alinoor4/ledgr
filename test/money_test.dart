import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/money.dart';

void main() {
  test('parseMinor reads what the plan (Appendix B) lists', () {
    expect(parseMinor('Rs. 1,250.50'), 125050);
    expect(parseMinor('Rs.500'), 50000);
    expect(parseMinor('Rs 1,250/-'), 125000);
    expect(parseMinor('Rs 0.5'), 50);
    expect(parseMinor('Rs.'), null);
  });

  test('evalMinor works out the keypad sum, × and ÷ first, to the paisa', () {
    expect(evalMinor('450'), 45000);
    expect(evalMinor('450+120.5'), 57050);
    expect(evalMinor('10+2×3'), 1600);
    expect(evalMinor('100−20÷4'), 9500);
    expect(evalMinor('1000÷3'), 33333);
    expect(evalMinor('0.1+0.2'), 30);
    expect(evalMinor('12.'), 1200);
    expect(evalMinor('100−250'), -15000); // the form refuses it: not above zero
    final overflow = List.filled(40, '999999999').join('×'); // past a double: infinity, not a crash
    for (final unfinished in ['', '12+', '−5', '5÷0', '1..2', '1-2', overflow, '$overflow−$overflow']) {
      expect(evalMinor(unfinished), isNull, reason: unfinished);
    }
  });

  test('formatMinor groups thousands and keeps the sign in front', () {
    expect(formatMinor(125050), 'Rs 1,250.50');
    expect(formatMinor(5), 'Rs 0.05');
    expect(formatMinor(0), 'Rs 0.00');
    expect(formatMinor(-120000), '-Rs 1,200.00');
  });

  test('without decimals formatMinor rounds to whole rupees', () {
    showDecimals = false;
    addTearDown(() => showDecimals = true);
    expect(formatMinor(125050), 'Rs 1,251');
    expect(formatMinor(125049), 'Rs 1,250');
    expect(formatMinor(-50), '-Rs 1');
    expect(formatMinor(-40), 'Rs 0'); // not "-Rs 0"
  });
}
