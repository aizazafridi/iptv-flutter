part of '../profile_selection_screen.dart';

extension _MobileProfiles on _ProfileSelectionScreenState {
  Widget touchProfiles() => SafeArea(
    child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 28),
      children: [
        Text(
          'Stremora',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 24,
            color: context.skin.accent,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Who’s watching?',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
        if (widget.error != null) Text(widget.error!),
        for (final profile in widget.profiles)
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              leading: ProfileAvatar(profile.avatar, size: 44),
              title: Text(profile.name),
              onTap: selecting ? null : () => chooseProfile(profile.id),
              trailing: IconButton(
                tooltip: 'Manage profile',
                onPressed: selecting ? null : () => widget.onManage(profile),
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
          ),
        if (widget.profiles.length < 5)
          FilledButton.icon(
            onPressed: selecting ? null : widget.onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Add profile'),
          ),
        if (widget.onRestore != null)
          TextButton(
            onPressed: widget.onRestore,
            child: const Text('Restore from Google Drive'),
          ),
      ],
    ),
  );
}
