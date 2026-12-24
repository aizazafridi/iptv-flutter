part of '../music_videos_screen.dart';

extension _MobileMusic on MusicVideosScreenState {
  Widget touchMusic() {
    void choose(String name, [String? id]) {
      category = name;
      channel = id;
      query = '';
      load();
    }

    final groups = [...musicCategories.keys, 'My Favorites', 'Recently Played'];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Music Videos'),
        actions: [
          IconButton(
            tooltip: 'Search music',
            onPressed: openSearch,
            icon: const Icon(Icons.search),
          ),
          DropdownButton<String>(
            value: library.region,
            items: [
              for (final region in ['CA', 'US', 'PK', 'IN', 'GB'])
                DropdownMenuItem(value: region, child: Text(region)),
            ],
            onChanged: (value) async {
              if (value == null) return;
              library.region = value;
              await persist(library.save);
              if (mounted) load();
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          itemCount:
              videos.length +
              1 +
              (next != null && category != 'All Music' ? 1 : 0),
          itemBuilder: (_, i) {
            if (i == 0) {
              return Column(
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final label in ['All Music', ...groups])
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: ChoiceChip(
                              label: Text(label),
                              selected: label == category,
                              onSelected: (_) => choose(label),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (error.isNotEmpty)
                    TextButton(onPressed: load, child: Text('$error · Retry')),
                  if (stale) const Text('Cached videos'),
                  if (category == 'All Music') ...[
                    for (final e in library.channels.entries)
                      ListTile(
                        leading: const Icon(Icons.subscriptions),
                        title: Text(e.value),
                        onTap: () => choose(e.value, e.key),
                      ),
                    for (final g in groups)
                      ListTile(
                        title: Text(g),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => choose(g),
                      ),
                  ] else if (videos.isEmpty && !busy)
                    const ListTile(title: Text('No videos found')),
                ],
              );
            }
            if (i > videos.length) {
              return TextButton(
                onPressed: busy ? null : () => load(more: true),
                child: const Text('Load more'),
              );
            }
            final v = videos[i - 1];
            return ListTile(
              onTap: () => details(v),
              leading: BrowsingModeSettings.instance.lite
                  ? null
                  : SizedBox(
                      width: 88,
                      height: 50,
                      child: SharedArtworkImage(
                        imageUrl: v.image,
                        fit: BoxFit.cover,
                      ),
                    ),
              title: Text(
                v.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(v.channel),
            );
          },
        ),
      ),
    );
  }
}
