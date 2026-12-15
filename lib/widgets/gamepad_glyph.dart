import 'package:flutter/material.dart';
import 'package:neostation/providers/sqlite_config_provider.dart';
import 'package:provider/provider.dart';

/// Resolves Xbox button asset paths to their PS5 equivalents when
/// [usePs5] is enabled.
class GamepadGlyphAssets {
  static const String xboxA = 'assets/images/gamepad/Xbox_A_button.png';
  static const String xboxB = 'assets/images/gamepad/Xbox_B_button.png';
  static const String xboxX = 'assets/images/gamepad/Xbox_X_button.png';
  static const String xboxY = 'assets/images/gamepad/Xbox_Y_button.png';

  static const String ps5Cross = 'assets/images/gamepad/ps5_cross.png';
  static const String ps5Circle = 'assets/images/gamepad/ps5_circle.png';
  static const String ps5Square = 'assets/images/gamepad/ps5_square.png';
  static const String ps5Triangle = 'assets/images/gamepad/ps5_triangle.png';

  static String resolve(String assetPath, {required bool usePs5}) {
    if (!usePs5) return assetPath;
    switch (assetPath) {
      case xboxA:
        return ps5Cross;
      case xboxB:
        return ps5Circle;
      case xboxX:
        return ps5Square;
      case xboxY:
        return ps5Triangle;
      default:
        return assetPath;
    }
  }

  static String of(BuildContext context, String assetPath) {
    final provider = Provider.of<SqliteConfigProvider?>(context, listen: true);
    final usePs5 = provider?.usePs5ButtonGlyphs ?? false;
    return resolve(assetPath, usePs5: usePs5);
  }
}

/// Reactive builder that resolves an Xbox glyph path to PS5 when enabled.
class GamepadButtonGlyph extends StatelessWidget {
  final String xboxAssetPath;
  final Widget Function(BuildContext context, String iconPath) builder;

  const GamepadButtonGlyph({
    super.key,
    required this.xboxAssetPath,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedPath = GamepadGlyphAssets.of(context, xboxAssetPath);
    return builder(context, resolvedPath);
  }
}
