import 'stremora_theme.dart';
import 'package:flutter/material.dart';

ThemeData compactPlayerPanelTheme(BuildContext context) {
  final base = context.skin.prefs.originalColors
      ? ThemeData.dark().copyWith(extensions: [context.skin])
      : Theme.of(context);
  return base.copyWith(
    visualDensity: VisualDensity.compact,
    textTheme: base.textTheme.copyWith(
      bodyLarge: TextStyle(fontSize: 13, color: context.skin.text),
      bodyMedium: TextStyle(fontSize: 12, color: context.skin.text),
      bodySmall: TextStyle(fontSize: 11, color: context.skin.secondaryText),
      titleMedium: TextStyle(fontSize: 14, color: context.skin.text),
    ),
    listTileTheme: const ListTileThemeData(
      dense: true,
      minVerticalPadding: 2,
      contentPadding: EdgeInsets.symmetric(horizontal: 8),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        iconSize: 18,
        minimumSize: const Size(32, 32),
        padding: const EdgeInsets.all(4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
  );
}
