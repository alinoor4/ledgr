import 'package:intl/intl.dart';

/// "Rs. 1,250.50" → 125050 paisa. Reads the first number in [s]; null if there is none.
int? parseMinor(String s) {
  final m = RegExp(r'(\d[\d,]*)(?:\.(\d{1,2}))?').firstMatch(s);
  if (m == null) return null;
  return int.parse(m[1]!.replaceAll(',', '')) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

final _fmt = NumberFormat('#,##0.00');

/// 125050 → "Rs 1,250.50". The double is for display only; money is never stored as one.
String formatMinor(int minor) => '${minor < 0 ? '-' : ''}Rs ${_fmt.format(minor.abs() / 100)}';
