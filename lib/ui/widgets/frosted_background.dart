import 'dart:ui';

import 'package:flutter/material.dart';

import '../../theme/clipzy_tokens.dart';

class FrostedBackground extends StatelessWidget {
  const FrostedBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: isDark
                ? ClipzyGradients.appBackgroundDark
                : ClipzyGradients.appBackgroundLight,
          ),
        ),
        _BlurBlob(
          top: -140,
          left: -80,
          size: 280,
          colors: isDark
              ? [const Color(0x60833AB4), const Color(0x40E1306C)]
              : [const Color(0x90FF7EB3), const Color(0x50FF758C)],
        ),
        _BlurBlob(
          top: 90,
          right: -70,
          size: 230,
          colors: isDark
              ? [const Color(0x50833AB4), const Color(0x40B33771)]
              : [const Color(0x70FF9AC7), const Color(0x30D73F96)],
        ),
        _BlurBlob(
          bottom: -120,
          left: 30,
          size: 310,
          colors: isDark
              ? [const Color(0x50F77737), const Color(0x25962FBF)]
              : [const Color(0x50FFC07A), const Color(0x30F77737)],
        ),
      ],
    );
  }
}

class _BlurBlob extends StatelessWidget {
  const _BlurBlob({
    this.top,
    this.left,
    this.right,
    this.bottom,
    required this.size,
    required this.colors,
  });

  final double? top;
  final double? left;
  final double? right;
  final double? bottom;
  final double size;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      child: IgnorePointer(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 45, sigmaY: 45),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
