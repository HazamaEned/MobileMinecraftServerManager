import 'package:material_ui/material_ui.dart';

/// Cream and brown palette. Text colours meet WCAG AA on [background] and
/// [card].
abstract final class AppColors {
  static const background = Color(0xFFF7EFE0);
  static const card = Color(0xFFFFFAF0);
  static const border = Color(0xFFE0D0B8);
  static const inputBorder = Color(0xFFA58A6F);
  static const foreground = Color(0xFF3B2618);
  static const primary = Color(0xFF6F4A32);
  static const muted = Color(0xFF75604E);
  static const green = Color(0xFF3A6B2E);
  static const amber = Color(0xFF8A5208);
  static const red = Color(0xFFA3301F);
}

ThemeData buildAppTheme() {
  const scheme = ColorScheme.light(
    primary: AppColors.primary,
    onPrimary: AppColors.card,
    secondary: AppColors.primary,
    onSecondary: AppColors.card,
    surface: AppColors.card,
    onSurface: AppColors.foreground,
    onSurfaceVariant: AppColors.muted,
    outline: AppColors.inputBorder,
    outlineVariant: AppColors.border,
    error: AppColors.red,
    onError: AppColors.card,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  const buttonSize = Size(0, 48);

  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: color),
  );

  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: AppColors.border)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.primary,
      linearTrackColor: AppColors.border,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.card,
      border: inputBorder(AppColors.inputBorder),
      enabledBorder: inputBorder(AppColors.inputBorder),
      focusedBorder: inputBorder(AppColors.primary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: shape, minimumSize: buttonSize),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        minimumSize: buttonSize,
        foregroundColor: AppColors.primary,
        side: const BorderSide(color: AppColors.inputBorder),
      ),
    ),
  );
}
