import 'dart:ui';

import 'package:flutter/material.dart';

import '../../theme/clipzy_tokens.dart';

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = ClipzyRadius.card,
  });

  final Widget child;
  final EdgeInsets padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.18)
                  : ClipzyColors.border,
              width: 1.2,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                (isDark ? const Color(0xFF2A1A36) : Colors.white).withValues(
                  alpha: isDark ? 0.64 : 0.50,
                ),
                (isDark ? const Color(0xFF1A1223) : Colors.white).withValues(
                  alpha: isDark ? 0.56 : 0.20,
                ),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: ClipzyColors.violet.withValues(
                  alpha: isDark ? 0.24 : 0.18,
                ),
                blurRadius: 32,
                spreadRadius: -6,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
