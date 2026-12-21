import 'package:flutter/material.dart';

/// Identité Solea : orange soleil, police Manrope (IBM Plex Sans Arabic pour l'arabe).
class AppTheme {
  static const brand = Color(0xFFF28C1B);
  static const brandDeep = Color(0xFFC96A06);
  static const ok = Color(0xFF2E9E5B);
  static const danger = Color(0xFFD64545);

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final scheme = ColorScheme.fromSeed(seedColor: brand, brightness: b).copyWith(primary: brand);
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: 'Manrope',
      fontFamilyFallback: const ['IBMPlexSansArabic'],
      brightness: b,
    );
    return base.copyWith(
      scaffoldBackgroundColor: b == Brightness.light ? const Color(0xFFFBF7F2) : const Color(0xFF15120F),
      cardTheme: CardThemeData(
        elevation: 0,
        color: b == Brightness.light ? Colors.white : const Color(0xFF221D18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        margin: const EdgeInsets.symmetric(vertical: 6),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      ),
      appBarTheme: const AppBarTheme(centerTitle: false, backgroundColor: Colors.transparent, elevation: 0),
    );
  }
}
