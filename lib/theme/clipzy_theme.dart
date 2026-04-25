import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'clipzy_tokens.dart';

ThemeData buildClipzyTheme({Brightness brightness = Brightness.light}) {
  final isDark = brightness == Brightness.dark;
  final ink = isDark ? ClipzyColors.darkInk : ClipzyColors.ink;
  final inkMuted = isDark ? ClipzyColors.darkInkMuted : ClipzyColors.inkMuted;

  final baseText = GoogleFonts.plusJakartaSansTextTheme();

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: Colors.transparent,
    textTheme: baseText.copyWith(
      displayLarge: GoogleFonts.spaceGrotesk(
        fontSize: 46,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      displayMedium: GoogleFonts.spaceGrotesk(
        fontSize: 36,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      headlineMedium: GoogleFonts.spaceGrotesk(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      titleLarge: GoogleFonts.plusJakartaSans(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      titleMedium: GoogleFonts.plusJakartaSans(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      bodyLarge: GoogleFonts.plusJakartaSans(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        color: ink,
      ),
      bodyMedium: GoogleFonts.plusJakartaSans(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: inkMuted,
      ),
      labelLarge: GoogleFonts.plusJakartaSans(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    ),
    colorScheme: ColorScheme.fromSeed(
      seedColor: ClipzyColors.action,
      brightness: brightness,
      primary: ClipzyColors.action,
      secondary: ClipzyColors.violet,
      surface: isDark ? const Color(0xFF2D1B3E) : ClipzyColors.lilacMist,
      onSurface: ink,
    ),
  );
}
