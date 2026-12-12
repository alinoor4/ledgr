import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/categorise.dart';

void main() {
  test('the user\'s merchant map wins, then the keywords, then Other or Income', () {
    expect(categoryName('debit', 'Careem', {}), 'Transport');
    expect(categoryName('debit', 'FOODPANDA LAHORE', {}), 'Food');
    expect(categoryName('debit', 'K-Electric', {}), 'Bills');
    expect(categoryName('debit', 'Acme Notes by Acme', {}), 'Other');
    expect(categoryName('debit', 'careem', {'careem': 'Food'}), 'Food');
    expect(categoryName('debit', null, {}), 'Other');
    expect(categoryName('credit', null, {}), 'Miscellaneous');
    expect(categoryName('credit', 'Zain Abbas', {'zain abbas': 'Transfers'}), 'Transfers');
  });
}
