// Copied from TriTrack (github not public) lib/widgets/round_back_glyph.dart
// at commit 90967b6 on 2026-12-17; changes: none.

import 'package:flutter/material.dart';

import '../core/theme/design_tokens.dart';
import '../core/theme/new_look.dart';

/// The round back button's picture (rule 7 of the new look, task 11.391): a
/// chevron in a 40-point circle of the secondary fill. Given to the theme's
/// `actionIconTheme`, so every `BackButton` and every `AppBar`'s automatic
/// back button draws it; nothing on a screen asks for it.
class RoundBackGlyph extends StatelessWidget {
  const RoundBackGlyph({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: NewLook.backButtonSize,
      height: NewLook.backButtonSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark
            ? DesignTokens.secondaryFillDark
            : DesignTokens.secondaryFillLight,
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.arrow_back_ios_new,
        size: 18,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}
