import 'package:intl/intl.dart';

/// "Rs. 1,250.50" → 125050 paisa. Reads the first number in [s]; null if there is none.
int? parseMinor(String s) {
  final m = RegExp(r'(\d[\d,]*)(?:\.(\d{1,2}))?').firstMatch(s);
  if (m == null) return null;
  return int.parse(m[1]!.replaceAll(',', '')) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

/// Why [v] isn't an amount a person can type, or null when it is: up to 9 digits and 2 decimals, above zero
/// (zero too with [allowZero], for a wallet's initial amount).
String? checkAmount(String? v, {bool allowZero = false}) {
  final s = (v ?? '').trim();
  if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(s)) return 'Enter an amount like 250 or 250.50';
  return allowZero || parseMinor(s)! > 0 ? null : 'The amount must be more than zero';
}

/// What the add form's keypad sum comes to, in paisa: + − × ÷, with × and ÷ first, rounded to the paisa. null when
/// it isn't a finished sum ("", "12+"), divides by zero or is too big for a double. The doubles are only the working.
int? evalMinor(String sum) {
  if (!RegExp(r'^\d+(\.\d*)?([+−×÷]\d+(\.\d*)?)*$').hasMatch(sum)) return null;
  final numbers = [for (final m in RegExp(r'\d+(\.\d*)?').allMatches(sum)) parseMinor(m[0]!)! / 100];
  final ops = [for (final m in RegExp('[+−×÷]').allMatches(sum)) m[0]!];
  final terms = [numbers.first]; // added up at the end; × and ÷ fold into the term before them
  for (var i = 0; i < ops.length; i++) {
    final n = numbers[i + 1];
    if (ops[i] == '×') {
      terms.last *= n;
    } else if (ops[i] == '÷') {
      if (n == 0) return null;
      terms.last /= n;
    } else {
      terms.add(ops[i] == '+' ? n : -n);
    }
  }
  final paisa = terms.reduce((a, b) => a + b) * 100;
  return paisa.isFinite ? paisa.round() : null; // round() throws on infinity and NaN
}

/// 125000 → "1250", 125050 → "1250.50": what a person would type for it.
String plainMinor(int minor) =>
    minor % 100 == 0 ? '${minor ~/ 100}' : '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';

final _fmt = NumberFormat('#,##0.00');
final _whole = NumberFormat('#,##0');

/// Preferences' "Show decimals". LedgrApp sets it and redraws everything; amounts are only displayed this way (the
/// form and the CSV keep the paisa).
var showDecimals = true;

/// 125050 → "Rs 1,250.50", or "Rs 1,251" without decimals. The double is for display only; money is never stored as one.
String formatMinor(int minor) {
  final text = (showDecimals ? _fmt : _whole).format(minor.abs() / 100);
  return '${minor < 0 && text != '0' ? '-' : ''}Rs $text'; // a balance of -40 paisa isn't "-Rs 0"
}
