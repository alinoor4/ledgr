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

  test('formatMinor groups thousands and keeps the sign in front', () {
    expect(formatMinor(125050), 'Rs 1,250.50');
    expect(formatMinor(5), 'Rs 0.05');
    expect(formatMinor(0), 'Rs 0.00');
    expect(formatMinor(-120000), '-Rs 1,200.00');
  });
}
