import 'package:flutter/material.dart';

import 'app_colors.dart';

class AppTheme {
  AppTheme._();

  static TextStyle get heading => TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.accent);

  static TextStyle get paragraph => TextStyle(fontSize: 16, color: AppColors.text, height: 1.4);

  /// The theme in AppColors as they are now.
  static ThemeData get theme {
    final scheme = AppColors.light ? ColorScheme.light : ColorScheme.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: AppColors.light ? Brightness.light : Brightness.dark,
      primaryColor: AppColors.accent,
      scaffoldBackgroundColor: AppColors.background,
      colorScheme: scheme(
        primary: AppColors.accent,
        surface: AppColors.card,
        onSurface: AppColors.text,
        secondaryContainer: AppColors.border, // a chosen filter chip, not Material's teal
        onSecondaryContainer: AppColors.text,
        outline: AppColors.light ? AppColors.muted : null, // switches, fields, chips: not near-black in light
        outlineVariant: AppColors.light ? AppColors.border : null, // dividers
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onBar,
        elevation: 0,
        titleTextStyle: TextStyle(color: AppColors.onBar, fontSize: 20, fontWeight: FontWeight.w600),
        iconTheme: IconThemeData(color: AppColors.onBar),
      ),
      textTheme: TextTheme(
        headlineSmall: heading,
        bodyLarge: paragraph,
        bodyMedium: TextStyle(fontSize: 14, color: AppColors.text),
        labelSmall: TextStyle(fontSize: 12, letterSpacing: 0.8, fontWeight: FontWeight.w500, color: AppColors.text),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.text,
          side: BorderSide(color: AppColors.text),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.border,
        foregroundColor: AppColors.accent,
        shape: const CircleBorder(),
      ),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.appBar,
        indicatorColor: AppColors.border, // the pill behind the active tab
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? AppColors.accent : AppColors.text),
        ),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.text),
        ),
      ),
    );
  }
}
