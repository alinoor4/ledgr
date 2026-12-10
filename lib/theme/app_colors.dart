import 'package:flutter/material.dart';

/// LEDGR's colours, dark (its own look) or light (Preferences). LedgrApp sets [light] and redraws everything, so a
/// widget reads them as they are now: none of them can be const. Light text colours are 4.5:1 or better on the light
/// backgrounds.
class AppColors {
  AppColors._();

  static var light = false;

  static Color get background => light ? const Color(0xFFFFFBEA) : const Color(0xFF424242);
  static Color get appBar => light ? const Color(0xFFF1ECCF) : const Color(0xFF55574F);
  static Color get card => light ? const Color(0xFFFFFDF4) : const Color(0xFF4A4A3A);
  static Color get border => light ? const Color(0xFFD3CDA8) : const Color(0xFF6E6E5C);
  static Color get accent => light ? const Color(0xFF6B5B00) : const Color(0xFFFFF176);
  static Color get text => light ? const Color(0xFF2F2E1E) : const Color(0xFFF5F0D0);
  static Color get muted => light ? const Color(0xFF66634C) : const Color(0xFFB5B29A);
  static Color get income => light ? const Color(0xFF2E7031) : const Color(0xFF7BC47F);
  static Color get expense => light ? const Color(0xFFB3261E) : const Color(0xFFF4816A);
  static Color get warning => light ? const Color(0xFF8A5600) : const Color(0xFFFFB74D);

  /// The app bar's title and icons.
  static Color get onBar => light ? text : Colors.white;
}
