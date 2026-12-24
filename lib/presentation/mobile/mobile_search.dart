part of '../universal_search_screen.dart';

extension _MobileSearch on _UniversalSearchScreenState {
  Widget touchSearch(BuildContext context) {
    final rows = search.query.isEmpty
        ? search.recent
        : [
            for (final type in UniversalSearchController.order)
              if (search.filter == null || search.filter == type)
                ...?search.results[type],
          ];
    void submit(String value) {
      text.text = value;
      search.setQuery(value, immediate: true);
    }

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          controller: text,
          focusNode: input,
          decoration: InputDecoration(
            hintText: 'Search',
            suffixIcon: IconButton(
              tooltip: 'Clear search',
              icon: const Icon(Icons.clear),
              onPressed: () => submit(''),
            ),
          ),
          onChanged: search.setQuery,
          onSubmitted: (v) {
            submit(v);
            remember(v);
          },
        ),
      ),
      body: SafeArea(
        child: CustomScrollView(
          controller: scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final t in <ContentType?>[
                      null,
                      ...widget.provider.supportedTypes,
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          selected: search.filter == t,
                          label: Text(t?.label ?? 'All'),
                          onSelected: (_) => choose(t),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (search.pending)
              const SliverToBoxAdapter(child: LinearProgressIndicator()),
            if (search.errors.isNotEmpty)
              SliverToBoxAdapter(
                child: TextButton(
                  onPressed: search.reload,
                  child: const Text('Retry search'),
                ),
              ),
            if (search.query.isEmpty && recent.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final term in recent)
                        ActionChip(
                          label: Text(term),
                          onPressed: () => submit(term),
                        ),
                    ],
                  ),
                ),
              ),
            if (rows.isEmpty && !search.pending)
              const SliverToBoxAdapter(
                child: Center(child: Text('No results')),
              ),
            SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final item = rows[i];
                return ListTile(
                  leading: SizedBox(
                    width: 44,
                    child: item.artwork == null
                        ? const Icon(Icons.movie_outlined)
                        : SharedArtworkImage(
                            imageUrl: item.artwork.toString(),
                            fit: BoxFit.contain,
                          ),
                  ),
                  title: Text(item.name),
                  subtitle: Text(item.type.label),
                  onTap: () {
                    input.unfocus();
                    open(item);
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
