part of '../live_multiview_screen.dart';

extension _MobileMultiview on _LiveMultiviewScreenState {
  Widget touchMultiview() {
    final full = controller.expandedId != null;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  BackButton(onPressed: back),
                  if (!full) ...[
                    for (final n in [2, 3, 4])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('$n screens'),
                          selected: controller.count == n,
                          onSelected: (_) => layout(n),
                        ),
                      ),
                    IconButton(
                      tooltip: 'Settings',
                      onPressed: settings,
                      icon: const Icon(Icons.settings),
                    ),
                  ] else
                    TextButton.icon(
                      onPressed: () async {
                        await controller.collapse();
                        if (mounted) focusPanel(controller.selected);
                      },
                      icon: const Icon(Icons.grid_view),
                      label: const Text('Multi View'),
                    ),
                ],
              ),
            ),
            if (controller.warning != null)
              ListTile(
                title: Text(
                  controller.warning!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    controller.warning = null;
                    repaint();
                  },
                ),
              ),
            Expanded(
              child: closing
                  ? const ColoredBox(color: Colors.black)
                  : LayoutBuilder(
                      builder: (_, b) {
                        if (full || b.maxWidth > b.maxHeight) return grid();
                        return Column(
                          children: [
                            for (int i = 0; i < controller.count; i++)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(2),
                                  child: panel(i),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
            if (!full)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Channels',
                      onPressed: () => selectChannel(controller.selected),
                      icon: const Icon(Icons.playlist_play),
                    ),
                    IconButton(
                      tooltip: 'Swap',
                      onPressed: startSwap,
                      icon: const Icon(Icons.swap_horiz),
                    ),
                    IconButton(
                      tooltip: 'Listen',
                      onPressed: () =>
                          run(() => controller.listenTo(controller.selected)),
                      icon: const Icon(Icons.volume_up),
                    ),
                    IconButton(
                      tooltip: 'Layouts',
                      onPressed: layouts,
                      icon: const Icon(Icons.grid_view),
                    ),
                    IconButton(
                      tooltip: 'Exit',
                      onPressed: exit,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
