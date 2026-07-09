import 'package:flutter/material.dart';

/// Centralised colour tokens, including the "professional, high-visibility
/// hazard color-coding" required for Priority 1 & 2 cases. Kept in one
/// place so field-testing feedback on visibility can be tuned without
/// hunting through widget code.
class AppTheme {
  AppTheme._();

  static const Color background = Color(0xFF0B0F14);
  static const Color surface = Color(0xFF161C24);
  static const Color surfaceAlt = Color(0xFF1F2733);
  static const Color border = Color(0xFF2E3A48);
  static const Color textPrimary = Color(0xFFF2F5F7);
  static const Color textSecondary = Color(0xFFA7B4C2);

  static const Color accent = Color(0xFF2F9E77); // calm, non-alarming accent

  /// Priority 1 — absolute critical / life-threatening.
  static const Color priorityCriticalRed = Color(0xFFD32F2F);

  /// Priority 2 — critical.
  static const Color priorityCriticalOrange = Color(0xFFEF6C00);

  /// Priority 3 — urgent, but not immediately life-threatening.
  static const Color priorityUrgent = Color(0xFFF9A825);

  /// Priority 4/5 — routine / stable.
  static const Color priorityRoutine = Color(0xFF43A047);

  static Color colorForPriority(int priority) {
    return switch (priority) {
      1 => priorityCriticalRed,
      2 => priorityCriticalOrange,
      3 => priorityUrgent,
      _ => priorityRoutine,
    };
  }

  static String labelForPriority(int priority) {
    return switch (priority) {
      1 => 'P1 · CRITICAL',
      2 => 'P2 · CRITICAL',
      3 => 'P3 · Urgent',
      4 => 'P4 · Stable',
      _ => 'P5 · Routine',
    };
  }

  static ThemeData get themeData {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: background,
      colorScheme: base.colorScheme.copyWith(
        primary: accent,
        surface: surface,
        error: priorityCriticalRed,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: surface,
        foregroundColor: textPrimary,
        elevation: 0,
      ),
      cardTheme: const CardThemeData(
        color: surfaceAlt,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          side: BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
    );
  }
}
