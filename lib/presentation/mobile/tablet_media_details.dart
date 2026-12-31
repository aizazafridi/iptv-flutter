import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../application/watch_history.dart';
import '../../core/device/device_classifier.dart';
import '../../core/device/windows_preview.dart';
import '../../data/artwork_repository.dart';
import '../../data/omdb_ratings_service.dart';
import '../../data/tmdb_artwork_service.dart';
import '../../data/tmdb_cast_service.dart';
import '../../domain/iptv_provider.dart';
import '../../domain/models.dart';
import '../cast_wikipedia_dialog.dart';
import '../catalog_poster_artwork.dart';
import '../cinematic_movie_details.dart' show movieDisplayDuration;
import '../continue_watching_artwork.dart' show watchingTitle;
import '../details_screen.dart';
import '../episode_artwork.dart';
import '../hero_backdrop.dart' show HeroSizing;
import '../my_list_button.dart';
import '../shared_artwork_image.dart';
import '../stremora_theme.dart';
import '../title_access.dart';
import 'mobile_layout.dart';

part 'tablet_media_hero.dart';
part 'tablet_episodes.dart';

bool usesTabletDetails(BuildContext context) {
  if (!TouchScope.of(context)) return false;
  if (WindowsPreview.enabled && WindowsPreview.active(context)) {
    return WindowsPreview.tablet(context);
  }
  // The display stays tablet-sized when the app occupies a narrow split pane.
  final display = View.of(context).display;
  return MediaQuery.sizeOf(context).shortestSide >= MobileLayout.mediumWidth ||
      display.size.shortestSide / display.devicePixelRatio >=
          MobileLayout.mediumWidth;
}

class TabletDetailsLoading extends StatelessWidget {
  const TabletDetailsLoading({super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Stack(
      children: [
        ExcludeSemantics(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
            children: [
              for (final height in [170.0, 32.0, 100.0])
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: _Block(height: height),
                ),
            ],
          ),
        ),
        const BackButton(),
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: LinearProgressIndicator(semanticsLabel: 'Loading details'),
        ),
      ],
    ),
  );
}

class _Block extends StatelessWidget {
  final double height;
  const _Block({required this.height});
  @override
  Widget build(BuildContext context) => Container(
    height: height,
    decoration: BoxDecoration(
      color: context.skin.placeholder,
      borderRadius: BorderRadius.circular(context.skin.radius(12)),
    ),
  );
}

enum _Section {
  episodes('Episodes'),
  related('More like this'),
  cast('Cast & Crew'),
  details('Details');

  final String label;
  const _Section(this.label);
}

class TabletMediaDetailsPage extends StatefulWidget {
  final IptvProvider provider;
  final MediaDetails info;
  final Uri? logo;
  final List<MovieCredit> people;
  final MovieRatings ratings;
  final List<ContentItem> related;
  final bool loadingRelated, loadingCast;
  final String? action;
  final VoidCallback? play, restart, trailer;
  final VoidCallback more;
  final TabletSeason? series;
  final TmdbArtworkService? service;
  const TabletMediaDetailsPage({
    super.key,
    required this.provider,
    required this.info,
    required this.logo,
    required this.people,
    required this.ratings,
    required this.related,
    required this.action,
    required this.play,
    required this.restart,
    required this.trailer,
    required this.more,
    this.loadingRelated = false,
    this.loadingCast = false,
    this.series,
    this.service,
  });
  @override
  State<TabletMediaDetailsPage> createState() => _TabletDetailsState();
}

class _TabletDetailsState extends State<TabletMediaDetailsPage> {
  _Section? chosen;
  final scroll = ScrollController();
  final heroKey = GlobalKey();
  final offsets = <_Section, double>{};
  late final artwork = (widget.service ?? TmdbArtworkService.configured)
      .heroArtwork(widget.info)
      .timeout(const Duration(seconds: 4), onTimeout: () => const HeroArtwork())
      .catchError((_) => const HeroArtwork());

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void switchTab(_Section from, _Section to) {
    if (to == from) return;
    final height = heroKey.currentContext?.size?.height ?? 0;
    offsets[from] = scroll.offset;
    final target = offsets[to] ?? math.min(height, scroll.offset);
    setState(() => chosen = to);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients && chosen == to) {
        scroll.jumpTo(target.clamp(0, scroll.position.maxScrollExtent));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final skin = context.skin;
    final season = widget.series;
    final info = widget.info;
    final facts = <String, String>{
      'Released': info.releaseDate.isEmpty
          ? info.item.releaseYear?.toString() ?? ''
          : info.releaseDate,
      'Genre': info.genre,
      'Language': info.language,
      'Classification': info.ageRating,
      if (season == null) 'Runtime': tabletRuntime(info.duration),
      'Director': info.director,
      'Cast': info.cast,
    }..removeWhere((_, value) => value.trim().isEmpty);
    final tabs = [
      if (season != null && season.seasons.isNotEmpty) _Section.episodes,
      if (widget.related.isNotEmpty) _Section.related,
      if (widget.people.isNotEmpty) _Section.cast,
      if (facts.isNotEmpty || info.synopsis.trim().isNotEmpty) _Section.details,
    ];
    final current = tabs.contains(chosen) ? chosen : tabs.firstOrNull;
    final width = MediaQuery.sizeOf(context).width;
    final pad = width < 700 ? 16.0 : 28.0;
    return Material(
      color: skin.background,
      child: SafeArea(
        child: Stack(
          children: [
            CustomScrollView(
              controller: scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: TabletMediaHero(
                    key: heroKey,
                    page: widget,
                    artwork: artwork,
                    pad: pad,
                  ),
                ),
                if (tabs.isNotEmpty)
                  PinnedHeaderSliver(
                    child: Material(
                      color: skin.background,
                      child: Container(
                        padding: const EdgeInsets.only(left: 62),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: skin.divider),
                          ),
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final tab in tabs)
                                Semantics(
                                  selected: current == tab,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(
                                          color: tab == current
                                              ? skin.accent
                                              : skin.background,
                                          width: 3,
                                        ),
                                      ),
                                    ),
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(48, 54),
                                        foregroundColor: current == tab
                                            ? skin.text
                                            : skin.secondaryText,
                                        textStyle: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: current == tab
                                                  ? FontWeight.bold
                                                  : FontWeight.w500,
                                              fontSize: 16,
                                            ),
                                      ),
                                      onPressed: () => switchTab(current!, tab),
                                      child: Text(tab.label),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (season != null && season.seasons.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No episodes available'),
                    ),
                  ),
                if (current == _Section.episodes && season != null) ...[
                  SliverToBoxAdapter(
                    child: _SeasonSelector(season: season, pad: pad),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 32),
                    sliver: _EpisodeGrid(
                      page: widget,
                      season: season,
                      artwork: artwork,
                    ),
                  ),
                ] else if (current != null)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 20, pad, 32),
                    sliver: switch (current) {
                      _Section.related => _RelatedGrid(page: widget),
                      _Section.cast => _People(people: widget.people),
                      _ => SliverList.list(
                        children: [
                          if (info.synopsis.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: SelectableText(
                                info.synopsis,
                                style: TextStyle(
                                  height: 1.55,
                                  fontSize: 16,
                                  color: skin.text,
                                ),
                              ),
                            ),
                          for (final fact in facts.entries)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text.rich(
                                TextSpan(
                                  text: '${fact.key}   ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: skin.secondaryText,
                                  ),
                                  children: [
                                    TextSpan(
                                      text: fact.value,
                                      style: TextStyle(
                                        fontWeight: FontWeight.normal,
                                        color: skin.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    },
                  ),
                if ((widget.loadingRelated ||
                        widget.loadingCast && widget.people.isEmpty) &&
                    chosen == null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(pad),
                      child: Semantics(
                        label: widget.loadingRelated
                            ? 'Loading related titles'
                            : 'Loading cast',
                        child: const _Block(height: 72),
                      ),
                    ),
                  ),
              ],
            ),
            Positioned(
              left: 8,
              top: 3,
              child: Material(
                color: skin.controls,
                shape: const CircleBorder(),
                child: BackButton(
                  color: skin.text,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _People extends StatelessWidget {
  final List<MovieCredit> people;
  const _People({required this.people});
  @override
  Widget build(BuildContext context) => SliverList.builder(
    itemCount: people.length,
    itemBuilder: (_, i) {
      final person = people[i];
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: SizedBox.square(
          dimension: 48,
          child: ClipOval(
            child: person.photo == null
                ? const Icon(Icons.person_outline)
                : SharedArtworkImage(
                    imageUrl: person.photo.toString(),
                    kind: ArtworkKind.cast,
                    reuseThumbnail: true,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => const Icon(Icons.person_outline),
                  ),
          ),
        ),
        title: Text(person.name),
        subtitle: person.role.isEmpty ? null : Text(person.role),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showCastWikipedia(context, person),
      );
    },
  );
}

class _RelatedGrid extends StatelessWidget {
  final TabletMediaDetailsPage page;
  const _RelatedGrid({required this.page});
  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(15);
      final count = ((bounds.crossAxisExtent + 16) / math.max(156, scale * 9))
          .floor()
          .clamp(1, 8);
      final width = (bounds.crossAxisExtent - (count - 1) * 16) / count;
      return SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: count,
          mainAxisExtent: width * 1.5 + 10 + (scale * 1.3).ceil() * 2,
          mainAxisSpacing: 20,
          crossAxisSpacing: 16,
        ),
        itemCount: page.related.length,
        itemBuilder: (_, i) {
          final item = page.related[i];
          return Semantics(
            button: true,
            child: InkWell(
              key: ValueKey(item.id),
              onTap: () =>
                  withTitleAccess(context, page.provider, item, () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            DetailsScreen(provider: page.provider, item: item),
                      ),
                    );
                  }),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: 2 / 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        context.skin.radius(10),
                      ),
                      child: CatalogPosterArtwork(
                        item: item,
                        provider: page.provider,
                        posterPixels:
                            (width * MediaQuery.devicePixelRatioOf(context))
                                .ceil(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Text(
                      watchingTitle(item),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: context.skin.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
