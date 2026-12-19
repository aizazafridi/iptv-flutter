import 'package:flutter/material.dart';
import '../application/theme_preferences.dart';

class AppTextScaler extends TextScaler {
  final TextScaler system;
  final double factor;
  const AppTextScaler(this.system, this.factor);
  @override
  double scale(double size) => system.scale(size) * factor;
  @override
  double get textScaleFactor => scale(14) / 14;
}

extension ScreenTheme on BuildContext {
  StremoraTheme get skin =>
      Theme.of(this).extension<StremoraTheme>() ?? StremoraTheme.classic;
}

/// The legacy argument keeps screen-specific Classic shades and radii intact.
class StremoraTheme extends ThemeExtension<StremoraTheme> {
  static final classic = StremoraTheme(const ThemePreferences());
  final ThemePreferences prefs;
  final bool reduced;
  StremoraTheme(this.prefs, {this.reduced = false});
  @override
  StremoraTheme copyWith({ThemePreferences? preferences, bool? reduced}) =>
      StremoraTheme(preferences ?? prefs, reduced: reduced ?? this.reduced);
  @override
  StremoraTheme lerp(StremoraTheme? other, double t) => other ?? this;
  bool get light => prefs.palette == AppPalette.arctic;
  late final background = Color(prefs.palette.background);
  late final surface = Color(prefs.palette.surface);
  late final text = light ? const Color(0xff172033) : Colors.white;
  late final secondary = Color.lerp(surface, text, .78)!;
  late final muted = Color.lerp(surface, text, .64)!;
  late final disabled = Color.lerp(surface, text, .46)!;
  late final secondarySurface = Color.lerp(surface, text, .05)!;
  late final elevated = Color.lerp(surface, text, .09)!;
  late final sidebar = Color.lerp(background, surface, .52)!;
  Color get navigation => background;
  late final requested = Color(prefs.accent.value ?? prefs.palette.accent);
  // Adjust only the displayed shade. The stored accent remains portable.
  Color readable(Color source, double ratio) {
    for (var i = 0; i <= 20; i++) {
      final shade = Color.lerp(source, text, i / 20)!;
      if (contrast(shade, background) >= ratio &&
          contrast(shade, surface) >= ratio) {
        return shade;
      }
    }
    return text;
  }

  late final accent = readable(requested, 3);
  late final label = readable(requested, 4.5);
  late final onAccent =
      contrast(accent, Colors.black) > contrast(accent, Colors.white)
      ? Colors.black
      : Colors.white;
  late final selected = Color.lerp(surface, accent, filled ? .31 : .18)!;
  late final hover = Color.lerp(surface, accent, .1)!;
  late final divider = Color.lerp(surface, text, .19)!;
  Color get card => surface;
  Color get cardBorder => divider;
  Color get dialog => secondarySurface;
  Color get icon => text;
  Color get selectedIcon => label;
  Color get focusBorder => accent;
  Color get progress => accent;
  Color get scrollbar => muted;
  Color get placeholder => secondarySurface;
  Color get controls => surface.withValues(alpha: .96);
  Color get success =>
      light ? const Color(0xff006b40) : const Color(0xff70e2a0);
  Color get warning => light ? const Color(0xff874900) : Colors.orangeAccent;
  Color get error => light ? const Color(0xffb21d28) : const Color(0xffff999f);
  Color get recording => light ? const Color(0xffbc1427) : Colors.redAccent;
  Color get live => recording;
  LinearGradient get heroGradient => LinearGradient(
    colors: [
      background,
      background.withValues(alpha: .88),
      background.withValues(alpha: .35),
      background.withValues(alpha: 0),
    ],
    stops: const [0, .4, .68, 1],
  );
  LinearGradient get gradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [surface, background],
  );
  BoxDecoration page(int legacy) => BoxDecoration(
    color: prefs['backgroundStyle'] == 'solid' ? background : canvas(legacy),
    gradient: prefs['backgroundStyle'] == 'gradient' ? gradient : null,
  );
  Color canvas(int old) =>
      prefs.classic ? Color(old) : background.withAlpha(old >> 24);
  Color panel(int old) =>
      prefs.classic ? Color(old) : surface.withAlpha(old >> 24);
  Color raised(int old) =>
      prefs.classic ? Color(old) : elevated.withAlpha(old >> 24);
  Color tint(int old) =>
      prefs.originalColors ? Color(old) : accent.withAlpha(old >> 24);
  Color get secondaryText => prefs.classic ? Colors.white70 : secondary;
  Color get mutedText => prefs.classic ? Colors.white54 : muted;
  Color get disabledText => prefs.classic ? Colors.white38 : disabled;
  Color get subtleBorder => prefs.classic ? Colors.white24 : divider;
  Color dim(int old) => prefs.classic ? Color(old) : secondary;
  Color ink(Color old) => prefs.classic
      ? old
      : switch (old) {
          Colors.white => text,
          Colors.white70 || Colors.white60 => secondary,
          Colors.white54 => muted,
          Colors.white38 => disabled,
          _ => text.withValues(alpha: old.a),
        };
  Color base(Color legacy, Color token) => prefs.classic ? legacy : token;
  Color foreground(Color legacy) => prefs.originalColors ? legacy : onAccent;
  Color highlight(Color legacy) => prefs.originalColors ? legacy : accent;
  Color active(Color legacy) =>
      prefs.originalColors && !filled ? legacy : selected;
  double radius(double legacy) => switch (prefs['cornerStyle']) {
    'sharp' => 1,
    'subtle' => 7,
    'rounded' => 14,
    _ => legacy,
  };
  double get cardRadius => radius(10);
  double get buttonRadius => radius(12);
  double get dialogRadius => radius(20);
  bool get filled => prefs['focusStyle'] == 'filled';
  double get borderWidth => prefs['focusStyle'] == 'border' ? 3 : 2;
  double zoom(double legacy) => switch (prefs['focusStyle']) {
    'default' => legacy,
    'scale' => 1.03,
    _ => 1,
  };
  double get glowIntensity => prefs['focusStyle'] == 'glow' ? .45 : 0;
  Color get focusGlow => accent.withValues(alpha: glowIntensity);
  List<BoxShadow>? shadow(bool focused) => focused && glowIntensity > 0
      ? [BoxShadow(color: focusGlow, blurRadius: 5)]
      : null;
  Duration motion(int ms) => reduced || prefs.off
      ? Duration.zero
      : Duration(
          milliseconds: prefs['animationStyle'] == 'smooth'
              ? (ms * 1.45).round().clamp(180, 360)
              : ms,
        );
  Curve get curve => Curves.easeOutCubic;

  ThemeData apply(ThemeData base) {
    final p = prefs;
    final custom = p['focusStyle'] != 'default';
    final rounded = p['cornerStyle'] != 'default';
    final colors = !p.originalColors;
    final brightness = light ? Brightness.light : Brightness.dark;
    final scheme = colors
        ? ColorScheme.fromSeed(
            seedColor: accent,
            brightness: brightness,
          ).copyWith(
            primary: accent,
            onPrimary: onAccent,
            secondary: accent,
            onSecondary: onAccent,
            primaryContainer: selected,
            onPrimaryContainer: text,
            secondaryContainer: selected,
            onSecondaryContainer: text,
            surface: surface,
            onSurface: text,
            onSurfaceVariant: secondary,
            error: error,
            surfaceContainer: secondarySurface,
            surfaceContainerHigh: elevated,
            surfaceContainerHighest: elevated,
          )
        : base.colorScheme;
    final theme = colors
        ? ThemeData(
            useMaterial3: true,
            fontFamily: 'Roboto',
            colorScheme: scheme,
            platform: base.platform,
            scaffoldBackgroundColor: p.classic
                ? base.scaffoldBackgroundColor
                : background,
            appBarTheme: AppBarTheme(
              backgroundColor: p.classic
                  ? base.scaffoldBackgroundColor
                  : navigation,
              foregroundColor: text,
            ),
            dividerColor: divider,
            disabledColor: disabled,
            hoverColor: hover,
            focusColor: accent.withValues(alpha: .25),
            progressIndicatorTheme: ProgressIndicatorThemeData(color: progress),
            scrollbarTheme: ScrollbarThemeData(
              thumbColor: WidgetStatePropertyAll(scrollbar),
            ),
            inputDecorationTheme: base.inputDecorationTheme.copyWith(
              fillColor: secondarySurface,
            ),
          )
        : base;
    ButtonStyle buttons(ButtonStyle? original, {bool primary = false}) {
      final style = original ?? const ButtonStyle();
      return style.copyWith(
        animationDuration: motion(150),
        shape: rounded
            ? WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(buttonRadius),
                ),
              )
            : null,
        backgroundColor: custom || colors
            ? WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.focused)
                    ? (primary ? accent : selected)
                    : null,
              )
            : null,
        foregroundColor: custom || colors
            ? WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.disabled)
                    ? disabled
                    : primary
                    ? onAccent
                    : label,
              )
            : null,
        side: custom || colors
            ? WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.focused)
                    ? BorderSide(
                        color: primary ? onAccent : focusBorder,
                        width: borderWidth,
                      )
                    : null,
              )
            : null,
        backgroundBuilder: custom
            ? (context, states, child) {
                final focused = states.contains(WidgetState.focused);
                return AnimatedScale(
                  scale: focused ? zoom(1) : 1,
                  duration: motion(120),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(buttonRadius),
                      boxShadow: shadow(focused),
                      color: filled && focused && !primary ? selected : null,
                    ),
                    child: child ?? const SizedBox.shrink(),
                  ),
                );
              }
            : null,
      );
    }

    final change =
        colors || custom || rounded || p.off || p['animationStyle'] == 'smooth';
    return theme.copyWith(
      extensions: [this],
      dialogTheme: theme.dialogTheme.copyWith(
        backgroundColor: colors ? dialog : null,
        shape: rounded
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(dialogRadius),
              )
            : null,
      ),
      inputDecorationTheme: rounded
          ? theme.inputDecorationTheme.copyWith(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(buttonRadius),
              ),
            )
          : null,
      textButtonTheme: change
          ? TextButtonThemeData(style: buttons(theme.textButtonTheme.style))
          : null,
      outlinedButtonTheme: change
          ? OutlinedButtonThemeData(
              style: buttons(theme.outlinedButtonTheme.style),
            )
          : null,
      filledButtonTheme: change
          ? FilledButtonThemeData(
              style: buttons(base.filledButtonTheme.style, primary: true),
            )
          : null,
      elevatedButtonTheme: change
          ? ElevatedButtonThemeData(
              style: buttons(theme.elevatedButtonTheme.style),
            )
          : null,
      iconButtonTheme: change
          ? IconButtonThemeData(style: buttons(theme.iconButtonTheme.style))
          : null,
    );
  }
}
