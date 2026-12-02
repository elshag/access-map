import 'package:flutter/material.dart';

/// Design tokens from docs/design/redesign-plan.md. Every status colour
/// passes WCAG 2.2 AA on its background (ratios in the plan).
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
    required this.primary,
    required this.primarySoft,
    required this.ok,
    required this.okSoft,
    required this.part,
    required this.partInk,
    required this.partSoft,
    required this.no,
    required this.noSoft,
    required this.unknown,
    required this.unknownSoft,
    required this.onStatus,
  });

  final Color background, surface, ink, muted, line, primary, primarySoft;
  final Color ok, okSoft, part, partInk, partSoft, no, noSoft, unknown, unknownSoft;

  /// Glyph colour on a solid status pin (white in light mode, dark in dark).
  final Color onStatus;

  static const light = AppColors(
    background: Color(0xFFF4F6F9),
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF14181F),
    muted: Color(0xFF4A5260),
    line: Color(0xFFDDE2EA),
    primary: Color(0xFF2F5BD3),
    primarySoft: Color(0xFFE6ECFB),
    ok: Color(0xFF1B7A4B),
    okSoft: Color(0xFFE3F3EA),
    part: Color(0xFFF2B84B),
    partInk: Color(0xFF8A5A00),
    partSoft: Color(0xFFFDF2DC),
    no: Color(0xFFB23A1F),
    noSoft: Color(0xFFFBE7E2),
    unknown: Color(0xFF5F6773),
    unknownSoft: Color(0xFFECEEF2),
    onStatus: Color(0xFFFFFFFF),
  );

  static const dark = AppColors(
    background: Color(0xFF12161C),
    surface: Color(0xFF1C222B),
    ink: Color(0xFFE8ECF2),
    muted: Color(0xFFA3ABB8),
    line: Color(0xFF2C3440),
    primary: Color(0xFF8FB0FF),
    primarySoft: Color(0xFF24304A),
    ok: Color(0xFF5BCB8E),
    okSoft: Color(0xFF173326),
    part: Color(0xFFF2B84B),
    partInk: Color(0xFFF2B84B),
    partSoft: Color(0xFF3A2F17),
    no: Color(0xFFFF8A73),
    noSoft: Color(0xFF3E211B),
    unknown: Color(0xFFA3ABB8),
    unknownSoft: Color(0xFF262D37),
    onStatus: Color(0xFF12161C),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) => t < 0.5 || other == null ? this : other;
}

extension AppTheme on BuildContext {
  AppColors get colors {
    final t = Theme.of(this);
    return t.extension<AppColors>() ?? (t.brightness == Brightness.dark ? AppColors.dark : AppColors.light);
  }
}

abstract final class Radii {
  static const field = 12.0;
  static const card = 20.0;
  static const sheet = 28.0;
}

ThemeData buildTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.light.primary,
    brightness: brightness,
  ).copyWith(
    primary: c.primary,
    onPrimary: brightness == Brightness.dark ? c.background : Colors.white,
    surface: c.surface,
    onSurface: c.ink,
    onSurfaceVariant: c.muted,
    outline: c.line,
    outlineVariant: c.line,
    error: c.no,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: brightness);
  final sized = base.textTheme
      .copyWith(
        headlineMedium: const TextStyle(fontSize: 28, height: 34 / 28, fontWeight: FontWeight.w700),
        titleLarge: const TextStyle(fontSize: 22, height: 28 / 22, fontWeight: FontWeight.w600),
        titleMedium: const TextStyle(fontSize: 18, height: 24 / 18, fontWeight: FontWeight.w600),
        bodyLarge: const TextStyle(fontSize: 17, height: 24 / 17),
        bodyMedium: const TextStyle(fontSize: 15, height: 20 / 15),
        labelLarge: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        bodySmall: const TextStyle(fontSize: 13, height: 18 / 13),
      )
      .apply(bodyColor: c.ink, displayColor: c.ink);
  final text = sized.copyWith(
    bodyMedium: sized.bodyMedium!.copyWith(color: c.muted),
    bodySmall: sized.bodySmall!.copyWith(color: c.muted),
  );
  final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(100));
  return base.copyWith(
    scaffoldBackgroundColor: c.background,
    textTheme: text,
    extensions: [c],
    appBarTheme: AppBarTheme(
      backgroundColor: c.background,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge?.copyWith(color: c.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        shape: pill,
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 56),
        shape: pill,
        foregroundColor: c.ink,
        side: BorderSide(color: c.line, width: 1.5),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), textStyle: text.labelLarge),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.surface,
      selectedColor: c.ink,
      side: BorderSide(color: c.line),
      shape: pill,
      labelStyle: TextStyle(
        color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? c.surface : c.ink),
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: TextStyle(color: c.surface, fontSize: 15, fontWeight: FontWeight.w600),
      checkmarkColor: c.surface,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.field),
        borderSide: BorderSide(color: c.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.field),
        borderSide: BorderSide(color: c.line),
      ),
    ),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: c.line,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.surface,
      indicatorColor: c.primarySoft,
      height: 72,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.ink),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(color: c.line, space: 1),
  );
}
