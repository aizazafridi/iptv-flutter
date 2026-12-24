part of '../recordings_library_screen.dart';

extension _MobileRecordings on _RecordingsLibraryScreenState {
  Widget touchRecordings(
    List<VideoRecording> rows,
    Map<String, int> numbers,
    int used,
  ) => PopScope(
    canPop: group == null && grouping == RecordingGroup.none,
    onPopInvokedWithResult: (pop, _) {
      if (!pop) back();
    },
    child: Column(
      children: [
        Row(
          children: [
            BackButton(
              onPressed: group != null || grouping != RecordingGroup.none
                  ? back
                  : () => Navigator.maybePop(context),
            ),
            const Expanded(
              child: Text(
                'Recordings',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              tooltip: 'Sort',
              onPressed: sort,
              icon: const Icon(Icons.sort),
            ),
            IconButton(
              tooltip: 'Options',
              onPressed: () => options(rows),
              icon: const Icon(Icons.more_vert),
            ),
          ],
        ),
        Expanded(
          child: grouping != RecordingGroup.none && group == null
              ? contents(rows, numbers)
              : ListView.builder(
                  itemCount: rows.length + 1,
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          children: [
                            Text(
                              '${fileSize(used)} recorded ${free == null ? '' : ' · $free free'}',
                            ),
                            TextField(
                              controller: search,
                              decoration: const InputDecoration(
                                hintText: 'Search recordings',
                                prefixIcon: Icon(Icons.search),
                              ),
                              onChanged: (_) => refreshSearch(),
                            ),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final t in tabTypes)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        label: Text(t?.label ?? 'All'),
                                        selected: library.tab == t,
                                        onSelected: (_) => tab(t),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (rows.isEmpty) const Text('No recordings found'),
                          ],
                        ),
                      );
                    }
                    final r = rows[i - 1];
                    final state = library.state(r.id);
                    return FutureBuilder(
                      future: previews.load(r),
                      builder: (_, s) {
                        final image = s.data?.image;
                        return ListTile(
                          onTap: () => play(r),
                          onLongPress: () => menu(r),
                          leading: SizedBox(
                            width: 72,
                            height: 46,
                            child: image == null
                                ? const Icon(Icons.video_library_outlined)
                                : Image.file(
                                    image,
                                    fit: BoxFit.contain,
                                    cacheWidth: 180,
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.movie),
                                  ),
                          ),
                          title: Text(state.name ?? r.displayTitle),
                          subtitle: Text(
                            [
                              r.item.type.label,
                              ?r.episodeCode,
                              MaterialLocalizations.of(
                                context,
                              ).formatMediumDate(r.created.toLocal()),
                              recordingTime(
                                int.tryParse(s.data?.info['ms'] ?? '') ??
                                    (state.length > 0
                                        ? state.length
                                        : r.durationMs),
                              ),
                              fileSize(r.bytes),
                              if (s.data?.missing == true) 'Unavailable',
                            ].join(' · '),
                          ),
                          trailing: IconButton(
                            tooltip: 'Recording options',
                            icon: const Icon(Icons.more_vert),
                            onPressed: () => menu(r),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    ),
  );
}
