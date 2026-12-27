part of '../universal_search_screen.dart';

extension _MobileSearch on _UniversalSearchScreenState {
  Widget touchSearch(BuildContext context) {
    final layout = MobileLayout(MediaQuery.of(context));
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
        title: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: layout.expanded
                ? MobileLayout.fieldWidth
                : double.infinity,
          ),
          child: TextField(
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
            if (layout.expanded)
              SliverPadding(
                padding: EdgeInsets.all(layout.pad),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: layout.resultColumns,
                    mainAxisExtent: (layout.text.scale(16) * 5 + 32).clamp(
                      116,
                      320,
                    ),
                    mainAxisSpacing: MobileLayout.gap,
                    crossAxisSpacing: MobileLayout.gap,
                  ),
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final item = rows[i];
                    return Material(
                      color: context.skin.surface,
                      borderRadius: BorderRadius.circular(
                        context.skin.radius(12),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          input.unfocus();
                          open(item);
                        },
                        child: Row(
                          children: [
                            SizedBox(
                              width: 76,
                              height: 114,
                              child: item.artwork == null
                                  ? Icon(
                                      item.type == ContentType.live
                                          ? Icons.live_tv
                                          : Icons.movie_outlined,
                                    )
                                  : SharedArtworkImage(
                                      imageUrl: item.artwork.toString(),
                                      posterPixels: 240,
                                      fit: BoxFit.contain,
                                    ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        height: 1.25,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      item.type.label,
                                      style: TextStyle(
                                        color: context.skin.secondaryText,
                                        fontSize: 13,
                                        height: 1.25,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              )
            else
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
