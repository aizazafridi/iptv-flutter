part of '../settings_screen.dart';

extension _MobileSettings on _SettingsScreenState {
  Widget touchSettings(List<SettingsCategory> available) {
    final layout = MobileLayout(MediaQuery.of(context));
    final dual = layout.dual;
    final menu = ListView(
      key: const PageStorageKey('touch-settings-menu'),
      primary: false,
      children: [
        for (final category in available)
          ListTile(
            selected: dual && category == selected,
            selectedTileColor: context.skin.accent.withValues(alpha: .14),
            leading: Icon(category.icon, color: context.skin.accent),
            title: Text(category.label),
            trailing: guarded(category)
                ? const Icon(Icons.lock_outline)
                : dual
                ? null
                : const Icon(Icons.chevron_right),
            onTap: () => enter(category),
          ),
      ],
    );
    return PopScope(
      canPop: dual || !inContent,
      onPopInvokedWithResult: (pop, _) {
        if (!pop && !dual && inContent) returnToMenu();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(!dual && inContent ? selected.label : 'Settings'),
          leading: BackButton(
            onPressed: !dual && inContent
                ? returnToMenu
                : () => Navigator.maybePop(context),
          ),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (_, box) => Row(
              children: [
                SizedBox(
                  width: dual
                      ? layout.menuWidth
                      : inContent
                      ? 0
                      : box.maxWidth,
                  child: dual || !inContent ? menu : null,
                ),
                if (dual || inContent)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: dual ? layout.pad : 12,
                      ),
                      child: panel(dual, 1),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
