part of '../settings_screen.dart';

extension _MobileSettings on _SettingsScreenState {
  Widget touchSettings(List<SettingsCategory> available) => PopScope(
    canPop: !inContent,
    onPopInvokedWithResult: (pop, _) {
      if (!pop && inContent) returnToMenu();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(inContent ? selected.label : 'Settings'),
        leading: BackButton(
          onPressed: inContent
              ? returnToMenu
              : () => Navigator.maybePop(context),
        ),
      ),
      body: SafeArea(
        top: false,
        child: inContent
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: panel(false, 1),
              )
            : ListView(
                children: [
                  for (final category in available)
                    ListTile(
                      leading: Icon(category.icon, color: context.skin.accent),
                      title: Text(category.label),
                      trailing: Icon(
                        guarded(category)
                            ? Icons.lock_outline
                            : Icons.chevron_right,
                      ),
                      onTap: () => enter(category),
                    ),
                ],
              ),
      ),
    ),
  );
}
