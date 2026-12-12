import 'package:flutter/material.dart';

import 'app_colors.dart';

class AppTheme {
  AppTheme._();

  /// Plus Jakarta Sans, bundled in `assets/fonts` (a font fetched at run time would need the INTERNET permission).
  static const font = 'PlusJakartaSans';

  static TextStyle get heading =>
      TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.text, letterSpacing: -0.3);

  static TextStyle get paragraph => TextStyle(fontSize: 16, color: AppColors.text, height: 1.45);

  /// A style that names the font: widgets that set their whole text style (app bar, buttons, snack bar) don't take
  /// it from the theme.
  static TextStyle _s(double size, FontWeight weight, [Color? color]) =>
      TextStyle(fontFamily: font, fontSize: size, fontWeight: weight, color: color ?? AppColors.text);

  static bool _on(Set<WidgetState> s) => s.contains(WidgetState.selected);

  /// The theme in AppColors as they are now. Every surface is set, so nothing falls back to Material's purple.
  static ThemeData get theme {
    final light = AppColors.light;
    final round14 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    final round24 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(24));
    OutlineInputBorder field(Color c, [double width = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: c, width: width),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: light ? Brightness.light : Brightness.dark,
      fontFamily: font,
      primaryColor: AppColors.primary,
      scaffoldBackgroundColor: AppColors.background,
      canvasColor: AppColors.background,
      dividerColor: AppColors.border,
      colorScheme: ColorScheme(
        brightness: light ? Brightness.light : Brightness.dark,
        primary: AppColors.primary,
        onPrimary: Colors.white,
        primaryContainer: AppColors.accentSoft,
        onPrimaryContainer: AppColors.text,
        secondary: AppColors.accent,
        onSecondary: Colors.white,
        secondaryContainer: AppColors.accentSoft, // a chosen chip or segment
        onSecondaryContainer: AppColors.text,
        tertiary: AppColors.income,
        onTertiary: Colors.white,
        error: AppColors.expense,
        onError: Colors.white,
        surface: AppColors.card,
        onSurface: AppColors.text,
        onSurfaceVariant: AppColors.muted,
        surfaceTint: Colors.transparent, // no Material tint on raised surfaces
        surfaceContainerLowest: AppColors.card,
        surfaceContainerLow: AppColors.card,
        surfaceContainer: AppColors.card,
        surfaceContainerHigh: AppColors.card,
        surfaceContainerHighest: AppColors.tint,
        outline: AppColors.muted,
        outlineVariant: AppColors.border,
        inverseSurface: AppColors.text,
        onInverseSurface: AppColors.background,
        inversePrimary: AppColors.accentSoft,
        shadow: Colors.black,
        scrim: Colors.black,
      ),
      textTheme: TextTheme(
        headlineSmall: heading,
        titleLarge: _s(20, FontWeight.w800),
        titleMedium: _s(16, FontWeight.w700),
        titleSmall: _s(14, FontWeight.w700),
        bodyLarge: paragraph,
        bodyMedium: _s(14, FontWeight.w500),
        bodySmall: _s(12, FontWeight.w500, AppColors.muted),
        labelLarge: _s(14, FontWeight.w700),
        labelMedium: _s(12, FontWeight.w600),
        labelSmall: _s(11, FontWeight.w700, AppColors.muted).copyWith(letterSpacing: 0.8),
      ),
      iconTheme: IconThemeData(color: AppColors.text),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: _s(20, FontWeight.w800),
        iconTheme: IconThemeData(color: AppColors.onBar),
      ),
      cardTheme: CardThemeData(
        color: AppColors.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: AppColors.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.card,
        surfaceTintColor: Colors.transparent,
        shape: round24,
        titleTextStyle: _s(20, FontWeight.w800),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: AppColors.card,
        modalBackgroundColor: AppColors.card,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppColors.border),
        ),
        textStyle: _s(14, FontWeight.w600),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(28))),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.text,
        contentTextStyle: _s(14, FontWeight.w600, AppColors.background),
        actionTextColor: light ? const Color(0xFFA5B4FC) : const Color(0xFF4F46E5),
        shape: round14,
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: AppColors.card,
        surfaceTintColor: Colors.transparent,
        shape: round24,
      ),
      timePickerTheme: TimePickerThemeData(backgroundColor: AppColors.card, shape: round24),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: AppColors.text, borderRadius: BorderRadius.circular(8)),
        textStyle: _s(12, FontWeight.w600, AppColors.background),
      ),
      dividerTheme: DividerThemeData(color: AppColors.border, thickness: 1, space: 1),
      listTileTheme: ListTileThemeData(
        iconColor: AppColors.muted,
        textColor: AppColors.text,
        titleTextStyle: _s(15, FontWeight.w600),
        subtitleTextStyle: _s(13, FontWeight.w500, AppColors.muted),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: AppColors.accent, linearTrackColor: AppColors.tint),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.tint,
        border: field(AppColors.border),
        enabledBorder: field(AppColors.border),
        focusedBorder: field(AppColors.accent, 1.5),
        errorBorder: field(AppColors.expense),
        focusedErrorBorder: field(AppColors.expense, 1.5),
        labelStyle: _s(14, FontWeight.w500, AppColors.muted),
        hintStyle: _s(14, FontWeight.w500, AppColors.muted),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.card,
        selectedColor: AppColors.accentSoft,
        showCheckmark: false,
        shape: const StadiumBorder(),
        side: WidgetStateBorderSide.resolveWith((s) => BorderSide(color: _on(s) ? AppColors.accent : AppColors.border)),
        labelStyle: _s(
          13,
          FontWeight.w600,
        ).copyWith(color: WidgetStateColor.resolveWith((s) => _on(s) ? AppColors.accent : AppColors.text)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => _on(s) ? Colors.white : AppColors.muted),
        trackColor: WidgetStateProperty.resolveWith((s) => _on(s) ? AppColors.on : AppColors.tint),
        trackOutlineColor: WidgetStateProperty.resolveWith((s) => _on(s) ? AppColors.on : AppColors.border),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => _on(s) ? AppColors.primary : Colors.transparent),
        side: BorderSide(color: AppColors.muted, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => _on(s) ? AppColors.accent : AppColors.muted),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: _s(16, FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.text,
          side: BorderSide(color: AppColors.border),
          shape: round14,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: _s(14, FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.accent, textStyle: _s(14, FontWeight.w700)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 3,
        highlightElevation: 6,
        shape: const CircleBorder(),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        indicatorColor: Colors.transparent, // the active tab is its colour and a dot, as in the reference
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: _on(s) ? AppColors.accent : AppColors.muted, size: 24),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => _s(11.5, _on(s) ? FontWeight.w700 : FontWeight.w600, _on(s) ? AppColors.accent : AppColors.muted),
        ),
      ),
    );
  }
}
