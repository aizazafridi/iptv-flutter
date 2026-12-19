import 'package:flutter/material.dart';

enum AppPalette {
  classic(
    'stremora_classic',
    'Stremora Classic',
    0xff0b1018,
    0xff151d28,
    0xff64b5f6,
  ),
  midnight(
    'midnight_black',
    'Midnight Black',
    0xff000000,
    0xff181818,
    0xffffffff,
  ),
  cinema('cinema_red', 'Cinema Red', 0xff141414, 0xff252525, 0xffe50914),
  royal('royal_purple', 'Royal Purple', 0xff100d1c, 0xff241b38, 0xffa78bfa),
  ocean('ocean_blue', 'Ocean Blue', 0xff071426, 0xff132b45, 0xff38bdf8),
  emerald('emerald_dark', 'Emerald Dark', 0xff091510, 0xff182c23, 0xff10b981),
  graphite('graphite', 'Graphite', 0xff202124, 0xff35363a, 0xffb0bec5),
  arctic('arctic_light', 'Arctic Light', 0xfff1f5f9, 0xffffffff, 0xff2563eb),
  golden('golden_cinema', 'Golden Cinema', 0xff12100c, 0xff29241a, 0xffd4af37);

  const AppPalette(
    this.id,
    this.label,
    this.background,
    this.surface,
    this.accent,
  );
  final String id, label;
  final int background, surface, accent;
}

enum Accent {
  original('default', 'Theme Default', null),
  blue('blue', 'Stremora Blue', 0xff00a8e1),
  red('red', 'Cinema Red', 0xffe50914),
  sky('sky', 'Sky Blue', 0xff38bdf8),
  purple('purple', 'Purple', 0xffa78bfa),
  emerald('emerald', 'Emerald', 0xff10b981),
  gold('gold', 'Gold', 0xffd4af37),
  orange('orange', 'Orange', 0xfff97316),
  pink('pink', 'Pink', 0xffec4899),
  teal('teal', 'Teal', 0xff14b8a6),
  silver('silver', 'Silver', 0xffb0bec5),
  white('white', 'White', 0xffffffff);

  const Accent(this.id, this.label, this.value);
  final String id, label;
  final int? value;
}

class ThemePreferences {
  static const options = {
    'focusStyle': {
      'default': 'Default',
      'border': 'Border',
      'glow': 'Glow',
      'scale': 'Scale',
      'filled': 'Filled',
    },
    'cornerStyle': {
      'default': 'Default',
      'sharp': 'Sharp',
      'subtle': 'Subtle Rounded',
      'rounded': 'Rounded',
    },
    'backgroundStyle': {
      'default': 'Theme Default',
      'solid': 'Solid',
      'gradient': 'Gradient',
      'ambient': 'Ambient Artwork',
    },
    'animationStyle': {'subtle': 'Subtle', 'off': 'Off', 'smooth': 'Smooth'},
    'fontSize': {'standard': 'Standard', 'small': 'Small', 'large': 'Large'},
  };
  final AppPalette palette;
  final Accent accent;
  final Map<String, String> _styles;
  const ThemePreferences({
    this.palette = AppPalette.classic,
    this.accent = Accent.original,
  }) : _styles = const {};
  ThemePreferences._(this.palette, this.accent, this._styles);
  String operator [](String key) => _styles[key] ?? options[key]!.keys.first;
  factory ThemePreferences.decode(Object? raw) {
    if (raw is! Map || raw['schemaVersion'] != 1) {
      return const ThemePreferences();
    }
    final palette = AppPalette.values
        .where((p) => p.id == raw['themeId'])
        .firstOrNull;
    if (palette == null) return const ThemePreferences();
    return ThemePreferences._(
      palette,
      Accent.values.where((a) => a.id == raw['accentColor']).firstOrNull ??
          Accent.original,
      {
        for (final e in options.entries)
          if (e.value.containsKey(raw[e.key])) e.key: raw[e.key] as String,
      },
    );
  }
  Map<String, Object> toJson() => {
    'schemaVersion': 1,
    'themeId': palette.id,
    'accentColor': accent.id,
    for (final key in options.keys) key: this[key],
  };
  ThemePreferences withValue(String field, String value) =>
      ThemePreferences.decode({...toJson(), field: value});
  double get fontScale => switch (this['fontSize']) {
    'small' => .9,
    'large' => 1.1,
    _ => 1.0,
  };
  bool get classic => palette == AppPalette.classic;
  bool get originalColors => classic && accent == Accent.original;
  bool get off => this['animationStyle'] == 'off';
}

double contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}
