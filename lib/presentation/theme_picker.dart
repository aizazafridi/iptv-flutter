import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../application/appearance.dart';
import '../application/theme_preferences.dart';
import 'stremora_theme.dart';
import 'settings_controls.dart';

Future<void> _apply(
  BuildContext context,
  AppAppearance app,
  ThemePreferences next,
) async {
  final skin = StremoraTheme(next);
  await app.apply(next);
  if (!context.mounted) return;
  final message =
      app.error ??
      (skin.requested != skin.accent
          ? 'Accent shade adjusted for contrast. Your color choice is saved.'
          : null);
  if (message != null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

Future<void> pickAccent(BuildContext context, AppAppearance app) async {
  final result = await showDialog<Accent>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Accent Color'),
      scrollable: true,
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final a in Accent.values)
              SettingsRow(
                a.label,
                leading: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(a.value ?? app.preferences.palette.accent),
                    border: Border.all(color: dialog.skin.muted),
                  ),
                ),
                autofocus: a == app.preferences.accent,
                chevron: false,
                value: a == app.preferences.accent ? '✓ Selected' : null,
                onTap: () => Navigator.pop(dialog, a),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
  if (context.mounted && result != null) {
    await _apply(
      context,
      app,
      app.preferences.withValue('accentColor', result.id),
    );
  }
}

class ThemePicker extends StatefulWidget {
  final AppAppearance app;
  const ThemePicker(this.app, {super.key});
  @override
  State<ThemePicker> createState() => _ThemePickerState();
}

class _ThemePickerState extends State<ThemePicker> {
  late int index = widget.app.preferences.palette.index;
  final nodes = List.generate(
    AppPalette.values.length,
    (i) => FocusNode(debugLabel: AppPalette.values[i].label),
  );
  final apply = FocusNode(debugLabel: 'Apply Theme'),
      cancel = FocusNode(debugLabel: 'Cancel');
  @override
  void dispose() {
    for (final node in [...nodes, apply, cancel]) {
      node.dispose();
    }
    super.dispose();
  }

  void highlight(int i) {
    setState(() => index = i);
    final target = nodes[i].context;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: context.skin.motion(140),
        alignment: .5,
      );
    }
  }

  KeyEventResult move(KeyEvent event, int columns) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (apply.hasFocus || cancel.hasFocus) {
      if (key == LogicalKeyboardKey.arrowUp) {
        nodes[index].requestFocus();
      } else if (key == LogicalKeyboardKey.arrowRight) {
        cancel.requestFocus();
      } else if (key == LogicalKeyboardKey.arrowLeft) {
        apply.requestFocus();
      } else {
        return KeyEventResult.ignored;
      }
    } else {
      final target = switch (key) {
        LogicalKeyboardKey.arrowLeft => index - 1,
        LogicalKeyboardKey.arrowRight => index + 1,
        LogicalKeyboardKey.arrowUp => index - columns,
        LogicalKeyboardKey.arrowDown => index + columns,
        _ => null,
      };
      if (target == null) return KeyEventResult.ignored;
      if (target >= nodes.length) {
        apply.requestFocus();
      } else if (target >= 0) {
        nodes[target].requestFocus();
      }
    }
    return KeyEventResult.handled;
  }

  Widget tile(int i, ThemePreferences prefs, bool current) {
    final skin = context.skin;
    final preview = StremoraTheme(prefs);
    final focused = nodes[i].hasFocus;
    return Padding(
      padding: const EdgeInsets.all(5),
      child: Semantics(
        selected: current,
        child: TextButton(
          focusNode: nodes[i],
          autofocus: current,
          onFocusChange: (value) {
            if (value) {
              highlight(i);
            } else if (mounted) {
              setState(() {});
            }
          },
          onPressed: () {
            highlight(i);
            apply.requestFocus();
          },
          style: TextButton.styleFrom(
            padding: const EdgeInsets.all(7),
            backgroundColor: focused ? skin.selected : skin.surface,
            foregroundColor: skin.text,
            side: BorderSide(
              color: focused ? skin.focusBorder : skin.divider,
              width: focused ? 3 : 1,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(skin.cardRadius),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Preview(preview),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  prefs.palette.label,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        children: [
                          for (final color in [
                            preview.background,
                            preview.surface,
                            preview.accent,
                            preview.text,
                          ])
                            Container(
                              width: 13,
                              height: 13,
                              margin: const EdgeInsets.only(right: 4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: color,
                                border: Border.all(color: skin.divider),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox.square(
                    dimension: 18,
                    child: current
                        ? Icon(
                            Icons.check_circle,
                            color: skin.label,
                            size: 18,
                            semanticLabel: 'Current theme',
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget grid(ThemePreferences active, int columns) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      child: Wrap(
        children: [
          for (final p in AppPalette.values)
            SizedBox(
              width: box.maxWidth / columns,
              child: tile(
                p.index,
                active.withValue('themeId', p.id),
                p == active.palette,
              ),
            ),
        ],
      ),
    ),
  );

  Widget largePreview(ThemePreferences active, ThemePreferences selected) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            selected.palette.label,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Flexible(child: _Preview(StremoraTheme(selected))),
          const SizedBox(height: 10),
          Text(
            'Current theme \u00b7 ${active.palette.label}',
            style: TextStyle(color: context.skin.secondary),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app,
    builder: (context, _) {
      final active = widget.app.preferences;
      final selected = active.withValue('themeId', AppPalette.values[index].id);
      final size = MediaQuery.sizeOf(context);
      final columns = size.width >= 1550 ? 4 : 3;
      final compact = size.height < 560;
      return Scaffold(
        body: SafeArea(
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) => move(event, columns),
            child: Padding(
              padding: EdgeInsets.all(compact ? 12 : 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Choose Your Theme',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(
                    'Highlight a theme to preview it. Choose Apply Theme to save.',
                    style: TextStyle(color: context.skin.secondary),
                  ),
                  SizedBox(height: compact ? 6 : 18),
                  Expanded(
                    child: Flex(
                      direction: size.width < 680
                          ? Axis.vertical
                          : Axis.horizontal,
                      children: [
                        Expanded(flex: 6, child: grid(active, columns)),
                        const SizedBox(width: 16, height: 8),
                        Expanded(
                          flex: 4,
                          child: largePreview(active, selected),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      FilledButton(
                        focusNode: apply,
                        onPressed: () => _apply(context, widget.app, selected),
                        child: const Text('Apply Theme'),
                      ),
                      const SizedBox(width: 18),
                      TextButton(
                        focusNode: cancel,
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// A vector layout drawn at one logical size for the grid and large preview.
class _Preview extends StatelessWidget {
  final StremoraTheme skin;
  const _Preview(this.skin);
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AspectRatio(
      aspectRatio: 16 / 9,
      child: FittedBox(
        child: MediaQuery.withNoTextScaling(
          child: SizedBox(
            width: 480,
            height: 270,
            child: ColoredBox(
              color: skin.background,
              child: Row(
                children: [
                  Container(
                    width: 42,
                    color: skin.sidebar,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        Icon(Icons.home_rounded, color: skin.selectedIcon),
                        for (final icon in [
                          Icons.movie,
                          Icons.live_tv,
                          Icons.music_note,
                          Icons.settings,
                        ])
                          Icon(icon, color: skin.secondary, size: 19),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 34,
                            color: skin.navigation,
                            child: Row(
                              children: [
                                Text(
                                  'STREMORA',
                                  style: TextStyle(
                                    color: skin.label,
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Spacer(),
                                Icon(Icons.search, color: skin.icon, size: 18),
                              ],
                            ),
                          ),
                          Container(
                            height: 106,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                skin.cardRadius,
                              ),
                              gradient: LinearGradient(
                                colors: [skin.surface, skin.selected],
                              ),
                            ),
                            child: Row(
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Northern Lights',
                                      style: TextStyle(
                                        color: skin.text,
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      '2026   ·   Adventure',
                                      style: TextStyle(
                                        color: skin.secondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: skin.accent,
                                        borderRadius: BorderRadius.circular(
                                          skin.buttonRadius,
                                        ),
                                      ),
                                      child: Text(
                                        '▶  Play',
                                        style: TextStyle(
                                          color: skin.onAccent,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                Icon(
                                  Icons.landscape_outlined,
                                  size: 84,
                                  color: skin.selectedIcon,
                                ),
                              ],
                            ),
                          ),
                          Text(
                            'Recently Added',
                            style: TextStyle(
                              color: skin.text,
                              fontWeight: FontWeight.bold,
                              height: 1.9,
                              fontSize: 14,
                            ),
                          ),
                          Row(
                            children: [
                              for (var i = 0; i < 7; i++)
                                Expanded(
                                  child: Container(
                                    height: 83,
                                    margin: const EdgeInsets.only(right: 6),
                                    decoration: BoxDecoration(
                                      color: i == 0
                                          ? skin.selected
                                          : skin.elevated,
                                      border: Border.all(
                                        color: i == 0
                                            ? skin.focusBorder
                                            : skin.cardBorder,
                                        width: i == 0 ? 3 : 1,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        skin.cardRadius,
                                      ),
                                      boxShadow: skin.shadow(i == 0),
                                    ),
                                    child: Icon(
                                      [
                                        Icons.landscape,
                                        Icons.dark_mode,
                                        Icons.waves,
                                        Icons.public,
                                      ][i % 4],
                                      color: i == 0
                                          ? skin.selectedIcon
                                          : skin.muted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
