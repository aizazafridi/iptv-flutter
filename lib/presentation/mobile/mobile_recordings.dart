part of '../recordings_library_screen.dart';

extension _MobileRecordings on _RecordingsLibraryScreenState {
  Widget touchRecordings(
    List<VideoRecording> rows,
    Map<String, int> numbers,
    int used,
  ) {
    final layout = MobileLayout(MediaQuery.of(context));
    return PopScope(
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
                : Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: layout.expanded ? 1080 : double.infinity,
                      ),
                      child: ListView.builder(
                        itemCount: rows.length + 1,
                        itemBuilder: (_, i) {
                          if (i == 0) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    '${fileSize(used)} recorded ${free == null ? '' : ' · $free free'}',
                                  ),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: layout.expanded
                                          ? MobileLayout.fieldWidth
                                          : double.infinity,
                                    ),
                                    child: TextField(
                                      controller: search,
                                      decoration: const InputDecoration(
                                        hintText: 'Search recordings',
                                        prefixIcon: Icon(Icons.search),
                                      ),
                                      onChanged: (_) => refreshSearch(),
                                    ),
                                  ),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        for (final t in tabTypes)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 6,
                                            ),
                                            child: ChoiceChip(
                                              label: Text(t?.label ?? 'All'),
                                              selected: library.tab == t,
                                              onSelected: (_) => tab(t),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (rows.isEmpty)
                                    const Text('No recordings found'),
                                ],
                              ),
                            );
                          }
                          return recordingRow(rows[i - 1], layout);
                        },
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget recordingRow(VideoRecording r, MobileLayout layout) {
    final state = library.state(r.id);
    return FutureBuilder(
      future: previews.load(r),
      builder: (_, s) {
        final image = s.data?.image;
        final metadata = [
          r.item.type.label,
          ?r.episodeCode,
          MaterialLocalizations.of(
            context,
          ).formatMediumDate(r.created.toLocal()),
          recordingTime(
            int.tryParse(s.data?.info['ms'] ?? '') ??
                (state.length > 0 ? state.length : r.durationMs),
          ),
          fileSize(r.bytes),
          if (s.data?.missing == true) 'Unavailable',
        ];
        if (layout.expanded) {
          return Card(
            margin: EdgeInsets.symmetric(horizontal: layout.pad, vertical: 5),
            child: InkWell(
              onTap: () => play(r),
              onLongPress: () => menu(r),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    SizedBox(
                      width: layout.dual ? 180 : 128,
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: image == null
                            ? const Icon(Icons.video_library_outlined)
                            : Image(
                                image: ResizeImage.resizeIfNeeded(
                                  480,
                                  null,
                                  image,
                                ),
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.movie),
                              ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.name ?? r.displayTitle,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Wrap(
                            spacing: 14,
                            runSpacing: 4,
                            children: [
                              for (final field in metadata)
                                Text(
                                  field,
                                  style: TextStyle(
                                    color: context.skin.secondaryText,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Recording options',
                      icon: const Icon(Icons.more_vert),
                      onPressed: () => menu(r),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return ListTile(
          onTap: () => play(r),
          onLongPress: () => menu(r),
          leading: SizedBox(
            width: 72,
            height: 46,
            child: image == null
                ? const Icon(Icons.video_library_outlined)
                : Image(
                    image: ResizeImage.resizeIfNeeded(180, null, image),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(Icons.movie),
                  ),
          ),
          title: Text(state.name ?? r.displayTitle),
          subtitle: Text(metadata.join(' · ')),
          trailing: IconButton(
            tooltip: 'Recording options',
            icon: const Icon(Icons.more_vert),
            onPressed: () => menu(r),
          ),
        );
      },
    );
  }
}
