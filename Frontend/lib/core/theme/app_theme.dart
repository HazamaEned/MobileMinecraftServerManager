import 'package:material_ui/material_ui.dart';

/// shadcn/ui-style zinc palette (dark).
abstract final class AppColors {
  static const background = Color(0xFF09090B);
  static const card = Color(0xFF111113);
  static const border = Color(0xFF27272A);
  static const foreground = Color(0xFFFAFAFA);
  static const muted = Color(0xFFA1A1AA);
  static const green = Color(0xFF4ADE80);
  static const amber = Color(0xFFFBBF24);
  static const red = Color(0xFFF87171);
}

ThemeData buildAppTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.foreground,
    onPrimary: AppColors.background,
    surface: AppColors.background,
    onSurface: AppColors.foreground,
    onSurfaceVariant: AppColors.muted,
    outline: AppColors.border,
    outlineVariant: AppColors.border,
    error: AppColors.red,
    onError: AppColors.background,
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
    inputDecorationTheme: InputDecorationTheme(
      border: inputBorder(AppColors.border),
      enabledBorder: inputBorder(AppColors.border),
      focusedBorder: inputBorder(AppColors.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: shape, minimumSize: buttonSize),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        minimumSize: buttonSize,
        foregroundColor: AppColors.foreground,
        side: const BorderSide(color: AppColors.border),
      ),
    ),
  );
}
