import 'stremora_theme.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../domain/models.dart';
import '../domain/iptv_provider.dart';
import '../application/category_locks.dart';
import '../data/last_live_channel.dart';
import '../data/locked_provider.dart';

class OnNowPanel extends StatefulWidget {
  final bool embedded;
  final FocusNode? entryFocusNode;
  final IptvProvider provider;
  final Future<List<EpgProgramme>> Function(ContentItem)? loadGuide;
  final Future<void> Function(ContentItem) onOpen;
  final ValueChanged<Future<Object?>>? onInitialLoad;
  const OnNowPanel({
    this.onInitialLoad,
    super.key,
    required this.provider,
    required this.onOpen,
    this.embedded = false,
    this.entryFocusNode,
    this.loadGuide,
  });
  @override
  State<OnNowPanel> createState() => _OnNowPanelState();
}

class _OnNowPanelState extends State<OnNowPanel> {
  late final recent = LastLiveChannel.forProvider(widget.provider);
  late Future<List<ContentItem>> channels = load();
  late final locks = CategoryLocks.forProvider(widget.provider);
  final guides = <String, Future<List<EpgProgramme>>>{};
  // Bound concurrent guide parsing as well as downloads. Each lane advances
  // independently, so one unresponsive channel cannot block the entire row.
  final _lanes = List.generate(2, (_) => Future<void>.value());
  int _generation = 0;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    widget.onInitialLoad?.call(channels);
    recent.changes.addListener(refresh);
    locks.addListener(refresh);
    timer = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
  }

  void refresh() {
    if (mounted) {
      setState(() {
        _generation++;
        guides.clear();
        channels = load();
      });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    recent.changes.removeListener(refresh);
    locks.removeListener(refresh);
    super.dispose();
  }

  Future<List<ContentItem>> load() async {
    final rows = await recent.recentChannels();
    await locks.load();
    final p = widget.provider;
    final visible = p is LockedProvider
        ? await p.visibleSavedItems(rows, excludeConfiguredLocks: true)
        : await locks.visibleItems(rows, excludeConfiguredLocks: true);
    return visible.take(5).toList();
  }

  Future<List<EpgProgramme>> guide(ContentItem item) =>
      guides.putIfAbsent(item.id, () {
        final lane = guides.length % _lanes.length;
        final generation = _generation;
        final result = _lanes[lane].then<List<EpgProgramme>>((_) {
          if (!mounted || generation != _generation) return <EpgProgramme>[];
          final shared = widget.loadGuide;
          if (shared != null) return shared(item);
          final provider = widget.provider;
          if (provider is! EpgProvider) return <EpgProgramme>[];
          return (provider as EpgProvider).getEpg(item);
        });
        widget.onInitialLoad?.call(result);
        _lanes[lane] = result.then<void>((_) {}, onError: (Object _) {});
        return result;
      });
  @override
  Widget build(BuildContext context) => Material(
    color: widget.embedded
        ? Colors.transparent
        : context.skin.panel(0xff191d24),
    borderRadius: BorderRadius.circular(context.skin.radius(14)),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'On now',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: FutureBuilder<List<ContentItem>>(
              future: channels,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      focusNode: widget.entryFocusNode,
                      onPressed: refresh,
                      child: const Text('Retry channels'),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return Focus(
                    focusNode: widget.entryFocusNode,
                    child: const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                }
                final rows = snapshot.data!;
                if (rows.isEmpty) {
                  return Focus(
                    focusNode: widget.entryFocusNode,
                    child: Center(
                      child: Text(
                        'Watch a channel to see what is on now.',
                        style: TextStyle(
                          color: context.skin.mutedText,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final item in rows)
                      Expanded(
                        child: ListTile(
                          minTileHeight: 0,
                          minVerticalPadding: 0,
                          focusNode: item.id == rows.first.id
                              ? widget.entryFocusNode
                              : null,
                          focusColor: context.skin.active(
                            const Color(0xff284f77),
                          ),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FutureBuilder<List<EpgProgramme>>(
                                  future: guide(item),
                                  builder: (context, snapshot) {
                                    final current = snapshot.data
                                        ?.where(
                                          (p) => p.isCurrent(DateTime.now()),
                                        )
                                        .firstOrNull;
                                    return Text(
                                      current?.title ??
                                          (snapshot.connectionState !=
                                                  ConnectionState.done
                                              ? 'Loading...'
                                              : 'Guide unavailable'),
                                      maxLines: 1,
                                      textAlign: TextAlign.right,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: context.skin.mutedText,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                          onTap: () => widget.onOpen(item),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
