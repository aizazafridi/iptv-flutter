import '../core/device/device_classifier.dart';
import 'stremora_theme.dart';
import 'dart:async';
import 'dart:io';
import '../data/recording_vault.dart';
import '../data/recording_library.dart';
import '../data/recording_preview.dart';
import 'activation_text_field.dart';
import 'media_horizontal_rail.dart';
import 'recording_card.dart';
import 'settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../application/watch_history.dart';
import '../application/category_locks.dart';
import '../data/video_recordings.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'player_screen.dart';
import 'smooth_page_route.dart';
import 'title_access.dart';
import 'lock_password_dialog.dart';
import 'widgets.dart';

import 'mobile/mobile_layout.dart';
part 'mobile/mobile_recordings.dart';

class RecordingsLibraryScreen extends StatefulWidget {
  final IptvProvider provider;
  final ContentType type;
  const RecordingsLibraryScreen({
    super.key,
    required this.provider,
    this.type = ContentType.live,
  }) : _verified = false;

  final bool _verified;
  const RecordingsLibraryScreen._verifiedVisit(this.provider, this.type)
    : _verified = true;

  static Future<bool> requestAccess(
    BuildContext context,
    IptvProvider provider,
  ) async {
    final locks = CategoryLocks.forProvider(provider);
    final category = CategoryLocks.recordingsCategory(ContentType.live);
    await locks.load();
    if (!context.mounted) return false;
    if (locks.hidden(category)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('This category is hidden.')));
      return false;
    }
    // A successful PIN applies only to this visit, even after a prior unlock.
    if (!locks.configured(category)) return true;
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => LockPasswordDialog(locks: locks),
    );
    return context.mounted &&
        pin != null &&
        locks.check(pin) &&
        !locks.hidden(category);
  }

  static Future<void> open(
    BuildContext context,
    IptvProvider provider,
    Future<void> Function(Widget) push, {
    ContentType type = ContentType.live,
  }) async {
    final locks = CategoryLocks.forProvider(provider);
    await locks.load();
    if (!context.mounted) return;
    final category = CategoryLocks.recordingsCategory(type);
    final protected = locks.configured(category);
    if (!await requestAccess(context, provider) || !context.mounted) return;
    if (locks.hidden(category) || locks.configured(category) != protected) {
      return;
    }
    await push(
      protected
          ? RecordingsLibraryScreen._verifiedVisit(provider, type)
          : RecordingsLibraryScreen(provider: provider, type: type),
    );
  }

  @override
  State<RecordingsLibraryScreen> createState() =>
      _RecordingsLibraryScreenState();
}

class _RecordingsLibraryScreenState extends State<RecordingsLibraryScreen> {
  late final store = VideoRecordings.forScope(
    WatchHistory.forProvider(widget.provider).scope,
  );
  late final locks = CategoryLocks.forProvider(widget.provider);
  late final library = RecordingLibrary.of(store);
  late final previews = RecordingPreviews(store);
  late Future<void> loading = load();
  final page = ScrollController();
  final grid = ScrollController();
  final rails = List.generate(4, (_) => GlobalKey<MediaHorizontalRailState>());
  final tabs = List.generate(4, (_) => FocusNode());
  final gridNodes = <int, FocusNode>{};
  final search = TextEditingController();
  final searchNode = FocusNode();
  final viewAllNodes = List.generate(4, (_) => FocusNode());
  final sections = <int>[];
  final tabTypes = <ContentType?>[
    null,
    ContentType.live,
    ContentType.movies,
    ContentType.series,
  ];
  RecordingGroup grouping = RecordingGroup.none;
  String? group;
  bool searching = false, showRecent = false, busy = false;
  String? selectedId;
  String? free;
  int activeRow = 0;
  int activeIndex = 0;
  int get currentTab => tabTypes.indexOf(library.tab);
  bool get inGrid =>
      library.tab != null || showRecent || searching || group != null;
  Future<void> load() async {
    await Future.wait([library.load(), locks.load()]);
    if (Platform.isAndroid) {
      try {
        final bytes = await const MethodChannel(
          'streamora/recordings',
        ).invokeMethod<int>('availableBytes');
        if (bytes != null && mounted) free = fileSize(bytes);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    previews.closed = true;
    for (final n in [
      ...tabs,
      ...gridNodes.values,
      ...viewAllNodes,
      searchNode,
    ]) {
      n.dispose();
    }
    page.dispose();
    grid.dispose();
    search.dispose();
    super.dispose();
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> persist() async {
    try {
      await library.save();
    } catch (_) {
      message('Could not save library preferences.');
    }
  }

  void resetView() {
    selectedId = null;
    activeIndex = 0;
    activeRow = 0;
    if (grid.hasClients) grid.jumpTo(0);
    if (page.hasClients) page.jumpTo(0);
  }

  void tab(ContentType? type, {bool recent = false}) {
    resetView();
    setState(() {
      library.tab = type;
      showRecent = recent;
      group = null;
      grouping = RecordingGroup.none;
    });
    tabs[currentTab].requestFocus();
    unawaited(persist());
  }

  void toggleSearch() {
    resetView();
    setState(() {
      searching = !searching;
      group = null;
      grouping = RecordingGroup.none;
      showRecent = false;
      search.clear();
    });
    if (searching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && searching) searchNode.requestFocus();
      });
    } else {
      tabs[currentTab].requestFocus();
    }
  }

  void back() {
    if (group != null) {
      setState(() => group = null);
    } else if (searching) {
      toggleSearch();
    } else if (showRecent || grouping != RecordingGroup.none) {
      tab(library.tab);
    }
  }

  Future<T?> choose<T extends Object>(
    String title,
    Map<T, String> choices, {
    T? current,
  }) => showDialog<T>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      children: [
        for (final e in choices.entries)
          ListTile(
            autofocus: e.key == (current ?? choices.keys.first),
            title: Text(e.value),
            trailing: e.key == current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(dialog, e.key),
          ),
      ],
    ),
  );

  Future<void> sort() async {
    final value = await choose('Sort by', {
      for (final s in RecordingSort.values) s: s.label,
    }, current: library.sort);
    if (value == null || !mounted) return;
    resetView();
    setState(() => library.sort = value);
    await persist();
  }

  Future<void> options(List<VideoRecording> rows) async {
    final selected =
        rows.where((r) => r.id == selectedId).firstOrNull ?? rows.firstOrNull;
    final choice = await choose('More Options', {
      if (selected != null)
        'item':
            'Recording options · ${library.state(selected.id).name ?? selected.displayTitle}',
      'group': 'Group by · ${grouping.label}',
    });
    if (!mounted) return;
    if (choice == 'item' && selected != null) {
      await menu(selected);
    } else if (choice == 'group') {
      final value = await choose('Group by', {
        for (final g in RecordingGroup.values) g: g.label,
      }, current: grouping);
      if (value == null || !mounted) return;
      resetView();
      setState(() {
        grouping = value;
        group = null;
        showRecent = false;
      });
    }
  }

  Future<void> play(VideoRecording row, {bool restart = false}) async {
    if (busy) return;
    busy = true;
    try {
      await withTitleAccess(context, widget.provider, row.item, () async {
        final file = await store.file(row.id);
        final stream = await RecordingStream.serve(file, row.bytes);
        try {
          if (!mounted) return;
          final state = library.state(row.id);
          final resume = restart || state.watched ? 0 : state.position;
          final route = SmoothPageRoute<void>(
            builder: (_) => PlayerScreen(
              source: PlaybackSource(
                uri: stream.uri,
                title: state.name ?? row.title,
              ),
              resumeAt: Duration(milliseconds: resume),
              onRecordingProgress: (position, length, completed) =>
                  library.progress(row.id, position, length, completed),
            ),
          );
          await Navigator.of(context).push(route);
          await route.completed;
        } finally {
          await stream.close();
        }
        if (mounted) setState(() {});
      });
    } catch (_) {
      message('Recording file unavailable. Check your storage and try again.');
    } finally {
      busy = false;
    }
  }

  Future<void> rename(VideoRecording row) async {
    final editor = TextEditingController(
      text: library.state(row.id).name ?? row.title,
    );
    final dialog = DialogRoute<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Rename Recording'),
        content: TextField(
          controller: editor,
          autofocus: true,
          maxLength: 120,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, editor.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final name = await Navigator.of(context).push(dialog);
    await dialog.completed;
    editor.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    await library.rename(row.id, name);
  }

  Future<void> menu(VideoRecording row) async {
    if (busy) return;
    final state = library.state(row.id);
    final action = await choose(state.name ?? row.title, {
      'play': state.position > 0 ? 'Resume' : 'Play',
      'restart': 'Play from Beginning',
      'rename': 'Rename Recording',
      'info': 'Recording Information',
      'watch': state.watched ? 'Mark as Unwatched' : 'Mark as Watched',
      'delete': 'Delete Recording',
    });
    if (!mounted || action == null) return;
    try {
      switch (action) {
        case 'play':
          await play(row);
        case 'restart':
          await play(row, restart: true);
        case 'rename':
          await rename(row);
        case 'info':
          final path = (await store.file(row.id)).path;
          if (!mounted) return;
          await showDialog<void>(
            context: context,
            builder: (_) => RecordingInformation(
              row: row,
              state: state,
              path: path,
              preview: previews.load(row),
            ),
          );
        case 'watch':
          await library.mark(row.id, !state.watched);
        case 'delete':
          if (!await confirmSetting(
                context,
                'Delete recording?',
                'Only “${state.name ?? row.title}” recorded on ${row.created.toLocal().toString().split('.').first} will be deleted.',
                'Delete',
              ) ||
              !mounted) {
            return;
          }
          await store.delete(row);
          await library.forget(row.id);
          if (mounted) {
            selectedId = null;
            WidgetsBinding.instance.addPostFrameCallback((_) => restoreFocus());
          }
      }
    } catch (_) {
      message('Could not update recording. Check storage access.');
    }
    if (mounted) setState(() {});
  }

  int gridCount = 0;
  void restoreFocus() {
    if (!mounted) return;
    if (inGrid && gridCount > 0) {
      final index = activeIndex.clamp(0, gridCount - 1);
      if (gridNodes[index]?.context != null) {
        gridNodes[index]!.requestFocus();
        return;
      }
    } else if (!inGrid && sections.isNotEmpty) {
      final row = sections.contains(activeRow) ? activeRow : sections.first;
      rails[row].currentState?.focusAt(activeIndex);
      return;
    }
    tabs[currentTab].requestFocus();
  }

  Widget card(
    VideoRecording r,
    int number,
    FocusNode node,
    int index, {
    int? rail,
  }) {
    void select() {
      selectedId = r.id;
      activeIndex = index;
      activeRow = rail ?? 0;
    }

    return RecordingCard(
      key: ValueKey(r.id),
      row: r,
      state: library.state(r.id),
      number: number,
      preview: previews.load(r),
      focus: node,
      inRail: rail != null,
      selected: select,
      play: () {
        select();
        unawaited(play(r));
      },
      menu: () {
        select();
        unawaited(menu(r));
      },
    );
  }

  Widget allRows(
    List<VideoRecording> rows,
    Map<String, int> numbers,
    double width,
    double height,
  ) {
    final byType = [
      (rows.toList()..sort((a, b) => b.created.compareTo(a.created)))
          .take(10)
          .toList(),
      for (final type in tabTypes.skip(1))
        rows.where((r) => r.item.type == type).toList(),
    ];
    sections
      ..clear()
      ..addAll([
        for (var i = 0; i < 4; i++)
          if (byType[i].isNotEmpty) i,
      ]);
    const labels = [
      'Recently Recorded',
      'Live TV Recordings',
      'Movie Recordings',
      'Series Recordings',
    ];
    void adjacent(int i, int step) {
      final next = sections.indexOf(i) + step;
      if (next < 0) {
        tabs[0].requestFocus();
      } else if (next < sections.length) {
        rails[sections[next]].currentState?.focusCurrent();
      }
    }

    return SingleChildScrollView(
      controller: page,
      child: Column(
        children: [
          for (final i in sections) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    labels[i],
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (i != 0 || rows.length > 10)
                  Focus(
                    canRequestFocus: false,
                    onKeyEvent: (_, e) {
                      if (e is KeyDownEvent &&
                          e.logicalKey == LogicalKeyboardKey.arrowDown) {
                        rails[i].currentState?.focusCurrent();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextButton(
                      focusNode: viewAllNodes[i],
                      onPressed: () => tab(tabTypes[i], recent: i == 0),
                      child: const Text('View All'),
                    ),
                  )
                else
                  const SizedBox(height: 44),
              ],
            ),
            MediaHorizontalRail(
              key: rails[i],
              count: byType[i].length,
              width: width,
              height: height,
              up: () => adjacent(i, -1),
              down: () => adjacent(i, 1),
              onLeftBoundary: i == 0 && rows.length <= 10
                  ? null
                  : () => viewAllNodes[i].requestFocus(),
              onRightBoundary: i == 0 && rows.length <= 10
                  ? null
                  : () => viewAllNodes[i].requestFocus(),
              itemBuilder: (index, node) {
                final row = byType[i][index];
                return card(row, numbers[row.id]!, node, index, rail: i);
              },
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  FocusNode gridNode(int index) => gridNodes.putIfAbsent(
    index,
    () => FocusNode(debugLabel: 'recording $index'),
  );
  Widget gridView(
    List<VideoRecording> rows,
    Map<String, int> numbers,
    int columns,
    double height,
  ) {
    gridCount = rows.length;
    Future<void> move(int index) async {
      if (index < 0) {
        tabs[currentTab].requestFocus();
        return;
      }
      if (index >= rows.length || !grid.hasClients) return;
      final node = gridNode(index);
      if (node.context == null) {
        grid.jumpTo(
          ((index ~/ columns) * height).clamp(
            0.0,
            grid.position.maxScrollExtent,
          ),
        );
        await WidgetsBinding.instance.endOfFrame;
      }
      if (mounted && node.context != null) node.requestFocus();
    }

    return GridView.builder(
      controller: grid,
      itemCount: rows.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisExtent: height,
      ),
      itemBuilder: (_, i) => Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowDown) {
            if (i ~/ columns < (rows.length - 1) ~/ columns) {
              move((i + columns).clamp(0, rows.length - 1));
            }
          } else if (key == LogicalKeyboardKey.arrowUp) {
            move(i - columns);
          } else if (key == LogicalKeyboardKey.arrowRight) {
            if (i % columns != columns - 1) move(i + 1);
          } else if (key == LogicalKeyboardKey.arrowLeft) {
            if (i % columns != 0) move(i - 1);
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: card(rows[i], numbers[rows[i].id]!, gridNode(i), i),
      ),
    );
  }

  Widget contents(List<VideoRecording> rows, Map<String, int> numbers) {
    if (rows.isEmpty) {
      sections.clear();
      gridCount = 0;
      return EmptyState(
        searching
            ? 'No matching recordings.'
            : library.tab == null
            ? 'No saved recordings for this account.'
            : 'No recordings in ${library.tab!.label}.',
      );
    }
    if (grouping != RecordingGroup.none && group == null) {
      final counts = <String, int>{};
      for (final r in rows) {
        counts.update(r.groupKey(grouping), (n) => n + 1, ifAbsent: () => 1);
      }
      final keys = counts.keys.toList();
      return ListView.builder(
        itemCount: keys.length,
        itemBuilder: (_, i) {
          final key = keys[i];
          return ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(key),
            trailing: Text('${counts[key]} recordings'),
            onTap: () {
              resetView();
              setState(() => group = key);
            },
          );
        },
      );
    }
    return LayoutBuilder(
      builder: (_, bounds) {
        final columns = (bounds.maxWidth / 215).floor().clamp(
          bounds.maxWidth < 320 ? 1 : 2,
          5,
        );
        final width = bounds.maxWidth / columns;
        final height =
            (width - 14) * 9 / 16 +
            14 +
            76 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
        return inGrid
            ? gridView(rows, numbers, columns, height)
            : allRows(rows, numbers, width, height);
      },
    );
  }

  void refreshSearch() => setState(() {});
  Widget libraryView() {
    final category = CategoryLocks.recordingsCategory(ContentType.live);
    if (locks.hidden(category) ||
        (locks.configured(category) && !widget._verified)) {
      return const EmptyState('Recordings are hidden or PIN protected.');
    }
    final allowed = store.entries
        .where(
          (r) =>
              !store.active.contains(r.id) &&
              locks.allowsItem(r.item) &&
              !locks.titleHidden(r.item) &&
              (r.item.categoryId == null ||
                  !locks.hidden(Category(r.item.categoryId!, '', r.item.type))),
        )
        .toList();
    final numbers = library.numbers(allowed);
    final used = store.entries.fold<int>(0, (total, r) => total + r.bytes);
    final rows = library.ordered(
      allowed.where(
        (r) =>
            (library.tab == null || r.item.type == library.tab) &&
            (group == null || r.groupKey(grouping) == group),
      ),
      search.text,
    );
    if (TouchScope.of(context)) return touchRecordings(rows, numbers, used);
    final compact = MediaQuery.sizeOf(context).width < 660;
    final nested =
        group != null ||
        searching ||
        showRecent ||
        grouping != RecordingGroup.none;
    return PopScope(
      canPop: !nested,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                BackButton(
                  onPressed: nested ? back : () => Navigator.maybePop(context),
                ),
                Expanded(
                  child: Text(
                    'Recordings',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 18 : 25,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (!compact)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text(
                      '${fileSize(used)} recorded${free == null ? '' : '  ·  $free free'}',
                      style: TextStyle(
                        color: context.skin.ink(Colors.white60),
                        fontSize: 12,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Search recordings',
                  icon: Icon(searching ? Icons.close : Icons.search),
                  onPressed: toggleSearch,
                ),
                IconButton(
                  tooltip: 'Sort',
                  icon: const Icon(Icons.sort),
                  onPressed: sort,
                ),
                IconButton(
                  tooltip: 'More Options',
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => options(rows),
                ),
              ],
            ),
            if (compact)
              Text(
                '${fileSize(used)} recorded${free == null ? '' : '  ·  $free free'}',
                style: TextStyle(
                  fontSize: 11,
                  color: context.skin.ink(Colors.white60),
                ),
              ),
            Focus(
              canRequestFocus: false,
              onKeyEvent: (_, e) {
                if (e is! KeyDownEvent ||
                    e.logicalKey != LogicalKeyboardKey.arrowDown ||
                    searching ||
                    (grouping != RecordingGroup.none && group == null) ||
                    rows.isEmpty) {
                  return KeyEventResult.ignored;
                }
                if (inGrid) {
                  final index = activeIndex.clamp(0, rows.length - 1);
                  (gridNodes[index]?.context != null
                          ? gridNode(index)
                          : gridNode(0))
                      .requestFocus();
                } else if (sections.isNotEmpty) {
                  rails[sections.first].currentState?.focusCurrent();
                }
                return KeyEventResult.handled;
              },
              child: Row(
                children: [
                  for (var i = 0; i < tabs.length; i++)
                    Flexible(
                      fit: compact ? FlexFit.tight : FlexFit.loose,
                      child: TextButton(
                        focusNode: tabs[i],
                        autofocus: currentTab == i,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 3 : 18,
                          ),
                          foregroundColor: i == currentTab
                              ? context.skin.text
                              : context.skin.secondaryText,
                          backgroundColor: i == currentTab
                              ? context.skin.active(const Color(0xff334e79))
                              : null,
                        ),
                        onPressed: () => tab(tabTypes[i]),
                        child: Text(tabTypes[i]?.label ?? 'All', maxLines: 1),
                      ),
                    ),
                ],
              ),
            ),
            if (searching)
              ActivationTextField(
                controller: search,
                focusNode: searchNode,
                autofocus: true,
                editOnDesktop: true,
                decoration: const InputDecoration(
                  hintText: 'Search recordings',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (_) {
                  resetView();
                  setState(() {});
                },
              ),
            if (group != null || showRecent)
              Text(
                group ?? 'Recently Recorded',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            const SizedBox(height: 6),
            Expanded(child: contents(rows, numbers)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.skin.canvas(0xff0b1018),
    body: Ink(
      decoration: context.skin.page(0xff0b1018),
      child: SafeArea(
        child: AsyncView(
          future: loading,
          retry: () => setState(() => loading = load()),
          builder: (_) => ListenableBuilder(
            listenable: Listenable.merge([store, locks]),
            builder: (_, _) => store.pendingEncryption == 0
                ? libraryView()
                : Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          'Some recordings are still unencrypted (${store.pendingEncryption}). Check free space and restart Stremora to retry.',
                        ),
                      ),
                      Expanded(child: libraryView()),
                    ],
                  ),
          ),
        ),
      ),
    ),
  );
}
