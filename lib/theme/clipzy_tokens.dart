import 'package:flutter/material.dart';

class ClipzyColors {
  const ClipzyColors._();

  static const Color ink = Color(0xFF2E1437);
  static const Color inkMuted = Color(0xFF6A4B75);
  static const Color orchid = Color(0xFFB333A5);
  static const Color magenta = Color(0xFFE1306C);
  static const Color violet = Color(0xFF833AB4);
  static const Color tangerine = Color(0xFFF77737);
  static const Color lilacMist = Color(0xFFF7EBFF);
  static const Color frost = Color(0xCCFFFFFF);
  static const Color border = Color(0x8CFFFFFF);
  static const Color surface = Color(0x4DFFFFFF);
  static const Color action = Color(0xFFE1306C);
  static const Color actionSoft = Color(0xFFB43FA0);
  static const Color darkInk = Color(0xFFF8E8FF);
  static const Color darkInkMuted = Color(0xFFD5BDE1);
}

class ClipzyGradients {
  const ClipzyGradients._();

  static const LinearGradient appBackgroundLight = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFF3FB), Color(0xFFFCE9FF), Color(0xFFFFE8F3)],
  );

  static const LinearGradient appBackgroundDark = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1B0E25), Color(0xFF2A1038), Color(0xFF1F1231)],
  );

  static const LinearGradient hero = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF833AB4), Color(0xFFE1306C), Color(0xFFF77737)],
  );

  static const LinearGradient action = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFD62976), Color(0xFF962FBF)],
  );
}

class ClipzySpacing {
  const ClipzySpacing._();

  static const double xs = 6;
  static const double sm = 10;
  static const double md = 16;
  static const double lg = 22;
  static const double xl = 30;
}

class ClipzyRadius {
  const ClipzyRadius._();

  static const double card = 24;
  static const double chip = 16;
  static const double button = 18;
}
