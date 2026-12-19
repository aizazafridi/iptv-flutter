import 'stremora_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'settings_controls.dart';

enum SettingsCategory {
  general('General', Icons.tune_rounded),
  playlists('Playlists', Icons.playlist_play_rounded),
  profiles('Profiles', Icons.people_outline_rounded),
  appearance('Themes & Appearance', Icons.palette_outlined),
  playback('Playback', Icons.play_circle_outline_rounded),
  subtitles('Audio & Subtitles', Icons.subtitles_outlined),
  live('Live TV & EPG', Icons.live_tv_outlined),
  recordings('Recordings', Icons.fiber_manual_record_outlined),
  cloud('Cloud Sync', Icons.cloud_outlined),
  parental('Parental Controls', Icons.shield_outlined),
  storage('Storage & Cache', Icons.storage_rounded),
  about('About', Icons.info_outline_rounded);

  final String label;
  final IconData icon;
  const SettingsCategory(this.label, this.icon);
}

class SettingsNavigation extends StatelessWidget {
  final List<SettingsCategory> categories;
  final SettingsCategory selected;
  final Map<SettingsCategory, FocusNode> nodes;
  final ValueChanged<SettingsCategory> activate;
  final bool dual;
  const SettingsNavigation({
    super.key,
    required this.categories,
    required this.selected,
    required this.nodes,
    required this.activate,
    required this.dual,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = settingsScale(context);
      final height = dual
          ? (box.maxHeight / categories.length).clamp(35.0, 46 * scale)
          : 58.0;
      return Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          final current = categories.indexWhere(
            (c) => nodes[c]!.hasPrimaryFocus,
          );
          if (current < 0 || event is KeyUpEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown) {
            final next = current + (key == LogicalKeyboardKey.arrowUp ? -1 : 1);
            if (next >= 0 && next < categories.length) {
              nodes[categories[next]]!.requestFocus();
            }
          } else if (key == LogicalKeyboardKey.arrowRight) {
            if (event is KeyDownEvent) activate(categories[current]);
          } else if (key != LogicalKeyboardKey.arrowLeft) {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: SingleChildScrollView(
          primary: false,
          child: Column(
            children: [
              for (final category in categories)
                _CategoryItem(
                  key: ValueKey(category),
                  category: category,
                  node: nodes[category]!,
                  selected: category == selected,
                  height: height,
                  dual: dual,
                  onTap: () => activate(category),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _CategoryItem extends StatefulWidget {
  final SettingsCategory category;
  final FocusNode node;
  final bool selected, dual;
  final double height;
  final VoidCallback onTap;
  const _CategoryItem({
    super.key,
    required this.category,
    required this.node,
    required this.selected,
    required this.height,
    required this.dual,
    required this.onTap,
  });
  @override
  State<_CategoryItem> createState() => _CategoryItemState();
}

class _CategoryItemState extends State<_CategoryItem> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final scale = settingsScale(context);
    final tint = focused || selected
        ? context.skin.text
        : context.skin.dim(0xffaebdd0);
    return Semantics(
      selected: selected,
      child: SettingsTarget(
        node: widget.node,
        autofocus: selected,
        onTap: widget.onTap,
        onFocus: (v) => setState(() => focused = v),
        child: AnimatedContainer(
          duration: settingsMotion(context),
          margin: const EdgeInsets.symmetric(vertical: 1),
          constraints: BoxConstraints(minHeight: widget.height - 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(context.skin.radius(10)),
            boxShadow: context.skin.shadow(focused),
            color: focused
                ? context.skin.active(const Color(0xff284967))
                : selected
                ? context.skin.active(const Color(0xff172e46))
                : Colors.transparent,
            border: Border.all(
              color: focused
                  ? context.skin.tint(0xff79c3ff)
                  : Colors.transparent,
              width: 2,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: widget.height * .48,
                decoration: BoxDecoration(
                  color: selected
                      ? context.skin.tint(0xff79c3ff)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              SizedBox(width: 11 * scale),
              Icon(
                widget.category.icon,
                size: 21 * scale,
                color: selected ? context.skin.tint(0xff79c3ff) : tint,
              ),
              SizedBox(width: 11 * scale),
              Expanded(
                child: Text(
                  widget.category.label,
                  style: TextStyle(
                    color: tint,
                    fontSize: widget.dual ? 16 * scale : 16,
                    fontWeight: selected || focused
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
              if (!widget.dual)
                Icon(Icons.chevron_right, color: context.skin.dim(0xffaebdd0)),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
