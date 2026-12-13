import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const settingsAccent = Color(0xff79c3ff);
const settingsMuted = Color(0xffaebdd0);
const settingsSurface = Color(0xff151e2a);
Duration settingsMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 150);
double settingsScale(BuildContext context) =>
    (MediaQuery.sizeOf(context).width / 1440).clamp(.86, 1.24);

ThemeData settingsTheme(ThemeData base) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xff64b5f6),
    brightness: Brightness.dark,
  ).copyWith(primary: settingsAccent, surface: settingsSurface);
  final buttons = ButtonStyle(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: Colors.white, width: 2)
          : null,
    ),
    overlayColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused) ? Colors.white24 : null,
    ),
  );
  return ThemeData.dark(useMaterial3: true).copyWith(
    platform: base.platform,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xff0b1018),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xff192536),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    textButtonTheme: TextButtonThemeData(style: buttons),
    filledButtonTheme: FilledButtonThemeData(style: buttons),
    focusColor: settingsAccent.withValues(alpha: .24),
  );
}

class SettingsGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const SettingsGroup(this.title, this.children, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 9),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              color: settingsAccent,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
              fontSize: 13 * settingsScale(context),
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: settingsSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: .06)),
          ),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  const Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: Colors.white10,
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// Only interactive rows join the remote's vertical focus order.
class SettingsRowNode extends FocusNode {
  SettingsRowNode(String label) : super(debugLabel: label);
}

class SettingsRow extends StatefulWidget {
  final String title;
  final String? detail, value, id;
  final IconData? icon;
  final Widget? leading;
  final bool destructive, autofocus, chevron;
  final bool? toggle;
  final VoidCallback? onTap;
  const SettingsRow(
    this.title, {
    super.key,
    this.detail,
    this.id,
    this.value,
    this.icon,
    this.leading,
    this.destructive = false,
    this.chevron = true,
    this.toggle,
    this.autofocus = false,
    this.onTap,
  });
  @override
  State<SettingsRow> createState() => _SettingsRowState();
}

class _SettingsRowState extends State<SettingsRow> {
  late final node = SettingsRowNode(widget.id ?? widget.title);
  bool focused = false;
  @override
  void didUpdateWidget(SettingsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    node.debugLabel = widget.id ?? widget.title;
  }

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.onTap != null;
    final scale = settingsScale(context);
    final color = widget.destructive ? const Color(0xffff999f) : Colors.white;
    final body = AnimatedContainer(
      duration: settingsMotion(context),
      constraints: BoxConstraints(minHeight: 60 * scale),
      padding: EdgeInsets.symmetric(
        horizontal: 15 * scale,
        vertical: 11 * scale,
      ),
      decoration: BoxDecoration(
        color: focused ? const Color(0xff263e57) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          width: 2,
          color: focused ? settingsAccent : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          if (widget.leading != null || widget.icon != null) ...[
            widget.leading ??
                Icon(
                  widget.icon,
                  size: 22 * scale,
                  color: widget.destructive
                      ? color
                      : focused
                      ? Colors.white
                      : settingsMuted,
                ),
            SizedBox(width: 13 * scale),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 17 * scale,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
                if (widget.detail != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      widget.detail!,
                      style: TextStyle(
                        fontSize: 14 * scale,
                        height: 1.3,
                        color: settingsMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (widget.value != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  widget.value!,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 16 * scale,
                    color: focused ? Colors.white : settingsMuted,
                  ),
                ),
              ),
            ),
          ],
          if (widget.toggle != null)
            ExcludeFocus(
              child: IgnorePointer(
                child: Switch(
                  value: widget.toggle!,
                  onChanged: active ? (_) => widget.onTap!() : null,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            )
          else if (active && widget.chevron)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Icon(
                Icons.chevron_right_rounded,
                color: focused ? Colors.white : settingsMuted,
                size: 22 * scale,
              ),
            ),
        ],
      ),
    );
    if (!active) return body;
    return SettingsTarget(
      node: node,
      autofocus: widget.autofocus,
      onTap: widget.onTap!,
      onFocus: (v) => setState(() => focused = v),
      child: body,
    );
  }
}

class SettingsTarget extends StatelessWidget {
  final FocusNode node;
  final bool autofocus;
  final VoidCallback onTap;
  final ValueChanged<bool> onFocus;
  final Widget child;
  const SettingsTarget({
    super.key,
    required this.node,
    required this.onTap,
    required this.onFocus,
    required this.child,
    this.autofocus = false,
  });
  @override
  Widget build(BuildContext context) => Focus(
    focusNode: node,
    autofocus: autofocus,
    onFocusChange: (v) {
      onFocus(v);
      if (v) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && node.hasPrimaryFocus) {
            final viewport =
                Scrollable.maybeOf(context)?.context.findRenderObject()
                    as RenderBox?;
            final box = context.findRenderObject() as RenderBox?;
            if (viewport == null || box == null || !box.hasSize) return;
            final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
            if (top < 0 || top + box.size.height > viewport.size.height) {
              Scrollable.ensureVisible(
                context,
                duration: settingsMotion(context),
                alignment: top < 0 ? 0 : 1,
              );
            }
          }
        });
      }
    },
    onKeyEvent: (_, event) {
      if (!const [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
        LogicalKeyboardKey.select,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.gameButtonA,
      ].contains(event.logicalKey)) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) onTap();
      return KeyEventResult.handled;
    },
    child: Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            node.requestFocus();
            onTap();
          },
          child: child,
        ),
      ),
    ),
  );
}

Future<T?> settingsChoice<T>(
  BuildContext context,
  String title,
  Map<T, String> options, {
  T? selected,
  String? description,
  T? destructive,
}) => showDialog<T>(
  context: context,
  builder: (dialog) => AlertDialog(
    scrollable: true,
    title: Text(title),
    content: SizedBox(
      width: 430,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (description != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                description,
                style: const TextStyle(color: settingsMuted),
              ),
            ),
          for (final entry in options.entries)
            SettingsRow(
              entry.value,
              autofocus: entry.key == (selected ?? options.keys.first),
              destructive: entry.key == destructive,
              chevron: false,
              icon: selected == null
                  ? null
                  : entry.key == selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              onTap: () => Navigator.pop(dialog, entry.key),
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

Future<bool> confirmSetting(
  BuildContext context,
  String title,
  String detail,
  String confirm,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffa53148),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ==
    true;
