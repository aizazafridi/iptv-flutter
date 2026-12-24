part of '../radio_screen.dart';

extension _MobileRadio on RadioScreenState {
  Widget touchRadio() => Scaffold(
    appBar: AppBar(
      title: const Text('Radio'),
      actions: [
        IconButton(
          tooltip: 'Search stations',
          onPressed: search,
          icon: const Icon(Icons.search),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView.builder(
        itemCount: stations.length + 1 + (hasMore ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == 0) {
            return Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final c in _categories)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: ChoiceChip(
                            label: Text(c),
                            selected: c == category,
                            onSelected: (_) => selectCategory(c),
                          ),
                        ),
                    ],
                  ),
                ),
                if (category == 'International')
                  DropdownButton<String>(
                    value: internationalCode,
                    items: [
                      for (final code in ['CA', 'GB', 'US'])
                        DropdownMenuItem(value: code, child: Text(code)),
                    ],
                    onChanged: (v) {
                      internationalCode = v!;
                      load();
                    },
                  ),
                if (loading) const LinearProgressIndicator(),
                if (error.isNotEmpty)
                  TextButton(onPressed: load, child: Text('$error · Retry')),
                if (stale) const Text('Cached stations'),
                if (!loading && stations.isEmpty)
                  const Text('No stations found'),
              ],
            );
          }
          if (i > stations.length) {
            return TextButton(
              onPressed: loadingMore ? null : () => load(more: true),
              child: const Text('Load more'),
            );
          }
          final s = stations[i - 1];
          return ListTile(
            onTap: () => play(s),
            title: Text(s.name),
            subtitle: Text(s.subtitle),
            leading: s.logoUrl == null
                ? const Icon(Icons.radio)
                : SizedBox(
                    width: 44,
                    child: SharedArtworkImage(
                      imageUrl: s.logoUrl!,
                      fit: BoxFit.contain,
                    ),
                  ),
            trailing: IconButton(
              tooltip: 'Favorite',
              onPressed: () => favorite(s),
              icon: Icon(
                library.liked(s) ? Icons.favorite : Icons.favorite_border,
              ),
            ),
          );
        },
      ),
    ),
    bottomNavigationBar: playback.station != null && playback.active
        ? SafeArea(
            child: _NowPlayingBanner(
              library: library,
              onOpen: () => showRadioPlayer(context, library),
            ),
          )
        : null,
  );
}
