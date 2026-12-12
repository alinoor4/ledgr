import 'package:flutter/material.dart';

/// LEDGR's colours: indigo on a cool white page (light) or on navy (dark), after the user's reference screens of
/// Dec 11. LedgrApp sets [light] and redraws everything, so a widget reads them as they are now: none of the getters can
/// be const. Every text colour is 4.5:1 or better on [background], [card] and [tint]; white text is 4.5:1 or better on
/// [primary], [expensePill] and the hero gradient.
class AppColors {
  AppColors._();

  static var light = false;

  static Color get background => light ? const Color(0xFFF6F8FC) : const Color(0xFF0D111D);
  static Color get appBar => background; // the bars are the page's own colour
  static Color get card => light ? const Color(0xFFFFFFFF) : const Color(0xFF161B2C);

  /// A panel inside a card, a field, an unselected pill.
  static Color get tint => light ? const Color(0xFFEFF2F8) : const Color(0xFF1D2338);
  static Color get border => light ? const Color(0xFFE3E7EF) : const Color(0xFF283049);
  static Color get accent => light ? const Color(0xFF4F46E5) : const Color(0xFF8B8EF8); // text and icons

  /// Behind a selected pill or chip. Accent and plain text read on it; income text does not (4.4:1).
  static Color get accentSoft => light ? const Color(0xFFE8E7FC) : const Color(0xFF262B55);
  static Color get text => light ? const Color(0xFF0F172A) : const Color(0xFFF3F5FA);
  static Color get muted => light ? const Color(0xFF5B6577) : const Color(0xFF97A1B5);
  static Color get income => light ? const Color(0xFF137A47) : const Color(0xFF45CD86);
  static Color get expense => light ? const Color(0xFFC9303C) : const Color(0xFFF2707C);
  static Color get warning => light ? const Color(0xFFA75A00) : const Color(0xFFF6B964);
  static Color get onBar => text;

  /// Filled buttons, the + button, the selected tab: white text goes on it.
  static Color get primary => light ? const Color(0xFF4F46E5) : const Color(0xFF5B5FEF);

  /// The selected Expense and Income pills: the reference's coral, and a green, dark enough for white text.
  static const expensePill = Color(0xFFC9303C);
  static const incomePill = Color(0xFF15803D);

  /// Bars, discs and slices, not text.
  static const incomeFill = Color(0xFF3FB984);
  static const expenseFill = Color(0xFFF2666E);
  static const warningFill = Color(0xFFF8B23E);

  /// The balance card at the top of Records, the drawer and the lock screen. White text on all of it.
  static List<Color> get hero =>
      light ? const [Color(0xFF4F46E5), Color(0xFF2E2A7E)] : const [Color(0xFF2B2A63), Color(0xFF15283F)];

  /// A budget bar's fill, left to right.
  static List<Color> get progress => light
      ? const [Color(0xFF5445E0), Color(0xFFAA5FA8), Color(0xFFEC7077)]
      : const [Color(0xFF5298F9), Color(0xFFA15FFE)];

  /// Switches that are on: the reference's green.
  static Color get on => light ? const Color(0xFF22A06B) : const Color(0xFF34B27B);
}
