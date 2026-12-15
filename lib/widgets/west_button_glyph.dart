import 'package:flutter/material.dart';
import 'package:neostation/providers/sqlite_config_provider.dart';
import 'package:neostation/utils/gamepad_nav.dart';
import 'package:neostation/utils/gamepad_translator.dart';
import 'package:provider/provider.dart';

/// Builds a button hint around the glyph for the active controller's West face
/// button.
///
/// Selects PS5 face button glyphs when [SqliteConfigProvider.usePs5ButtonGlyphs] is
/// enabled and falls back to Xbox glyphs when disabled.
///
/// West is drawn as X / Square — except on controllers that report West as Y
/// (see [GamepadEventTranslator.isWestReportedAsY]), where Y / Triangle is used.
class WestButtonGlyph extends StatelessWidget {
  final Widget Function(BuildContext context, String iconPath) builder;

  const WestButtonGlyph({super.key, required this.builder});

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<SqliteConfigProvider?>(context, listen: true);
    final usePs5 = provider?.usePs5ButtonGlyphs ?? false;

    return ValueListenableBuilder<GamepadInputType>(
      valueListenable: GamepadNavigation.activeWestButton,
      builder: (context, west, _) {
        final String iconPath;
        if (usePs5) {
          iconPath = west == GamepadInputType.buttonY
              ? 'assets/images/gamepad/ps5_triangle.png'
              : 'assets/images/gamepad/ps5_square.png';
        } else {
          iconPath = west == GamepadInputType.buttonY
              ? 'assets/images/gamepad/Xbox_Y_button.png'
              : 'assets/images/gamepad/Xbox_X_button.png';
        }
        return builder(context, iconPath);
      },
    );
  }
}
