import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../../domain/iptv_provider.dart';
import '../../data/tmdb_cast_service.dart';
import '../../data/omdb_ratings_service.dart';
import '../details_screen.dart';
import '../title_access.dart';
import '../my_list_button.dart';
import '../cast_wikipedia_dialog.dart';
import '../catalog_poster_artwork.dart';
import 'mobile_art.dart';
import 'mobile_layout.dart';
import '../continue_watching_artwork.dart' show watchingTitle;

class MobileDetails extends StatefulWidget {
  final MediaDetails info;
  final IptvProvider provider;
  final VoidCallback? play, restart, trailer;
  final Uri? logo;
  final bool resume;
  final List<MovieCredit> people;
  final MovieRatings ratings;
  final List<ContentItem> related;
  final Widget? seasonSelector;
  final SliverList? episodes;
  const MobileDetails({
    super.key,
    required this.info,
    required this.provider,
    required this.play,
    required this.restart,
    required this.trailer,
    required this.logo,
    required this.resume,
    required this.people,
    required this.ratings,
    required this.related,
    this.episodes,
    this.seasonSelector,
  });
  @override
  State<MobileDetails> createState() => _MobileDetailsState();
}

class _MobileDetailsState extends State<MobileDetails> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final layout = MobileLayout(MediaQuery.of(context));
    final side = layout.dual && layout.wide;
    final meta = [
      info.ageRating,
      info.duration,
      info.language,
      if (widget.ratings.imdb != null) 'IMDb ${widget.ratings.imdb}',
      if (widget.ratings.rottenTomatoes != null)
        'RT ${widget.ratings.rottenTomatoes}',
    ].where((s) => s.isNotEmpty).join(' · ');
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Flex(
              direction: side ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  flex: side ? 5 : 0,
                  fit: FlexFit.tight,
                  child: Stack(
                    children: [
                      MobileHero(
                        info: info,
                        logo: widget.logo,
                        separateTitle: layout.expanded,
                      ),
                      const Positioned(
                        left: 8,
                        top: 8,
                        child: Material(
                          color: Colors.black54,
                          shape: CircleBorder(),
                          child: BackButton(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  flex: side ? 4 : 0,
                  fit: FlexFit.tight,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (layout.expanded)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              watchingTitle(info.item),
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                        if (meta.isNotEmpty) Text(meta),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: widget.play,
                              icon: const Icon(Icons.play_arrow),
                              label: Text(widget.resume ? 'Resume' : 'Play'),
                            ),
                            MyListButton(
                              provider: widget.provider,
                              item: info.item,
                              showLabel: true,
                            ),
                            if (widget.resume)
                              TextButton(
                                onPressed: widget.restart,
                                child: const Text('Start over'),
                              ),
                            if (widget.trailer != null)
                              TextButton.icon(
                                onPressed: widget.trailer,
                                icon: const Icon(Icons.theaters),
                                label: const Text('Trailer'),
                              ),
                          ],
                        ),
                        if (info.synopsis.isNotEmpty) ...[
                          Text(
                            info.synopsis,
                            maxLines: expanded ? null : 4,
                            overflow: expanded
                                ? TextOverflow.visible
                                : TextOverflow.ellipsis,
                          ),
                          if (info.synopsis.length > 110)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () =>
                                    setState(() => expanded = !expanded),
                                child: Text(
                                  expanded ? 'Show less' : 'Read more',
                                ),
                              ),
                            ),
                        ],
                        if (widget.seasonSelector != null)
                          widget.seasonSelector!,
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (widget.episodes != null)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver:
                  side &&
                      layout.size.width >= 1050 &&
                      layout.text.scale(16) <= 20
                  ? SliverGrid(
                      delegate: widget.episodes!.delegate,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 24,
                        mainAxisExtent: layout.text.scale(16) * 7.5 + 32,
                      ),
                    )
                  : widget.episodes,
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.people.isNotEmpty) ...[
                    const Text(
                      'Cast & crew',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final person in widget.people)
                          ActionChip(
                            label: Text(person.name),
                            onPressed: () =>
                                showCastWikipedia(context, person, phone: true),
                          ),
                      ],
                    ),
                  ],
                  if (widget.related.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'You may also like',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 165,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: widget.related.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (_, i) {
                          final item = widget.related[i];
                          return Semantics(
                            label: item.name,
                            button: true,
                            child: InkWell(
                              onTap: () => withTitleAccess(
                                context,
                                widget.provider,
                                item,
                                () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) => DetailsScreen(
                                        provider: widget.provider,
                                        item: item,
                                      ),
                                    ),
                                  );
                                },
                              ),
                              child: SizedBox(
                                width: 110,
                                child: CatalogPosterArtwork(
                                  item: item,
                                  provider: widget.provider,
                                  posterPixels:
                                      (110 *
                                              MediaQuery.devicePixelRatioOf(
                                                context,
                                              ))
                                          .ceil(),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
