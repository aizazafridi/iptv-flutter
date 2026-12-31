part of 'tablet_media_details.dart';

class TabletMediaHero extends StatefulWidget {
  final TabletMediaDetailsPage page;
  final Future<HeroArtwork> artwork;
  final double pad;
  const TabletMediaHero({
    super.key,
    required this.page,
    required this.artwork,
    required this.pad,
  });
  @override
  State<TabletMediaHero> createState() => _TabletHeroState();
}

class _TabletHeroState extends State<TabletMediaHero> {
  ImageInfo? image;
  bool poster = false, loading = true;
  ImageStream? stream;
  ImageStreamListener? listener;
  Timer? timeout;
  String? demand;
  late Iterator<({String url, bool poster})> candidates;

  @override
  void initState() {
    super.initState();
    widget.artwork.then((art) {
      if (!mounted) return;
      // Use the larger dimension across rotations. A tablet never needs
      // the original TMDB file for this shallow banner.
      final media = MediaQuery.of(context);
      final sizing = HeroSizing(
        Size(media.size.longestSide, 360),
        media.devicePixelRatio,
        limited: true,
      );
      candidates = sizing.sources(widget.page.info, art).iterator;
      next();
    });
  }

  void detach() {
    timeout?.cancel();
    if (listener != null) stream?.removeListener(listener!);
    stream = null;
    listener = null;
    if (demand != null) ArtworkRepository.release(demand!, this);
    demand = null;
  }

  void next() {
    if (!mounted) return;
    detach();
    if (!candidates.moveNext()) {
      setState(() => loading = false);
      return;
    }
    final candidate = candidates.current;
    demand = candidate.url;
    ArtworkRepository.demand(candidate.url, this, ArtworkPriority.backdrop);
    final provider = ResizeImage(
      CachedNetworkImageProvider(
        candidate.url,
        cacheKey: ArtworkRepository.cacheKey(candidate.url),
        cacheManager: ArtworkRepository.instance,
      ),
      width: candidate.poster ? 500 : 1280,
      height: candidate.poster ? 750 : 800,
      policy: ResizeImagePolicy.fit,
    );
    stream = provider.resolve(createLocalImageConfiguration(context));
    listener = ImageStreamListener(
      (frame, _) {
        if (!mounted || demand != candidate.url) {
          frame.dispose();
          return;
        }
        final size = frame.image;
        if ((!candidate.poster &&
                (size.width <= size.height ||
                    size.width < 160 ||
                    size.height < 90)) ||
            math.min(size.width, size.height) < 32) {
          frame.dispose();
          next();
          return;
        }
        detach();
        setState(() {
          poster = candidate.poster;
          image = frame;
          loading = false;
        });
      },
      onError: (_, _) {
        if (mounted && demand == candidate.url) next();
      },
    );
    timeout = Timer(const Duration(seconds: 5), next);
    stream!.addListener(listener!);
  }

  @override
  void dispose() {
    detach();
    image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final width = b.maxWidth;
      final window = MediaQuery.sizeOf(context);
      final wide = width >= 840 && window.width > window.height;
      final pad = widget.pad;
      final base = context.skin.background;
      final clear = base.withValues(alpha: 0);
      final photo = image?.image;
      final backdrop = photo != null && !poster;
      final bannerHeight = wide
          ? (window.height * .46).clamp(302.0, 402.0)
          : math.min(width * .44, window.height * .255);
      final inset = wide && backdrop ? width * .49 : pad;
      final copy = _HeroCopy(page: widget.page, wide: wide);
      if (!backdrop) {
        final showPoster = poster && photo != null;
        final posterWidth = (width * .205).clamp(104.0, 196.0);
        final compact = width < 540;
        final cover = showPoster
            ? SizedBox(
                width: posterWidth,
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      context.skin.radius(12),
                    ),
                    child: RawImage(image: photo, fit: BoxFit.contain),
                  ),
                ),
              )
            : null;
        return DecoratedBox(
          key: ValueKey(
            loading
                ? 'tablet-art-loading'
                : showPoster
                ? 'tablet-poster'
                : 'tablet-text',
          ),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomCenter,
              colors: [context.skin.secondarySurface, base],
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 60, pad, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (compact && cover != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: cover,
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: copy),
                    if (!compact && (cover != null || loading)) ...[
                      SizedBox(width: pad),
                      cover ??
                          SizedBox(
                            width: width * .34,
                            child: const _Block(height: 164),
                          ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      }
      final scene = Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: wide ? .74 : 1,
              heightFactor: 1,
              child: RawImage(
                image: photo,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -.26),
              ),
            ),
          ),
          if (wide)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [base, ...context.skin.heroGradient.colors],
                  stops: const [0, .265, .46, .65, .80],
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [clear, base],
                stops: const [.62, 1],
              ),
            ),
          ),
        ],
      );
      return Stack(
        key: ValueKey(wide ? 'tablet-wide' : 'tablet-portrait'),
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: bannerHeight,
            child: scene,
          ),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: wide ? bannerHeight : 0),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                pad,
                wide ? 56 : bannerHeight - 8,
                inset,
                20,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                heightFactor: 1,
                child: copy,
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _HeroCopy extends StatelessWidget {
  final TabletMediaDetailsPage page;
  final bool wide;
  const _HeroCopy({required this.page, required this.wide});
  @override
  Widget build(BuildContext context) {
    final skin = context.skin;
    final info = page.info;
    final title = watchingTitle(info.item);
    final count = page.series?.seasons.where((s) => s > 0).length ?? 0;
    final rating =
        double.tryParse(info.rating.trim().split('/').first) ??
        info.item.rating;
    final year =
        RegExp(
          r'(?:19|20)\d{2}(?:\s*[–-]\s*(?:19|20)\d{2})?',
        ).firstMatch(info.releaseDate)?.group(0) ??
        info.item.releaseYear?.toString();
    final meta = [
      ?year,
      info.genre.trim(),
      if (count > 0) '$count ${count == 1 ? 'season' : 'seasons'}',
      if (page.series == null) tabletRuntime(info.duration),
      info.ageRating.trim(),
      if (page.ratings.imdb != null) 'IMDb ${page.ratings.imdb}',
      if (page.ratings.rottenTomatoes != null)
        'RT ${page.ratings.rottenTomatoes}',
      if (rating != null && rating > 0 && rating <= 10)
        'Provider ${rating.toStringAsFixed(1)}/10',
    ].where((v) => v.isNotEmpty).join('   ·   ');
    final text = Text(
      title,
      style: TextStyle(
        fontSize: wide ? 32 : 28,
        height: 1.12,
        color: skin.text,
        fontWeight: FontWeight.w800,
        letterSpacing: -.6,
      ),
    );
    final heading = page.logo == null
        ? text
        : Semantics(
            image: true,
            label: title,
            excludeSemantics: true,
            child: SharedArtworkImage(
              imageUrl: page.logo.toString(),
              kind: ArtworkKind.logo,
              placeholder: (_, _) => text,
              errorWidget: (_, _, _) => text,
              imageBuilder: (_, provider) => Image(
                image: ResizeImage.resizeIfNeeded(500, null, provider),
                width: wide ? 350 : 310,
                height: 68,
                fit: BoxFit.contain,
                alignment: Alignment.centerLeft,
                errorBuilder: (_, _, _) => text,
              ),
            ),
          );
    final button = TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: skin.text,
      backgroundColor: skin.controls,
      padding: const EdgeInsets.symmetric(horizontal: 14),
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (page.action != null)
          FilledButton.icon(
            onPressed: page.play,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(page.action!),
            style: FilledButton.styleFrom(
              backgroundColor: skin.accent,
              foregroundColor: skin.onAccent,
              minimumSize: const Size(108, 48),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
          ),
        MyListButton(
          provider: page.provider,
          item: info.item,
          showLabel: true,
          style: button,
        ),
        if (page.trailer != null)
          TextButton.icon(
            onPressed: page.trailer,
            icon: const Icon(Icons.theaters_outlined, size: 20),
            label: const Text('Trailer'),
            style: button,
          ),
        if (page.restart != null)
          IconButton(
            tooltip: 'Start over',
            onPressed: page.restart,
            icon: const Icon(Icons.replay),
            style: button,
          ),
        if (info.synopsis.isNotEmpty ||
            info.language.isNotEmpty ||
            info.director.isNotEmpty ||
            meta.isNotEmpty)
          IconButton(
            tooltip: 'More information',
            onPressed: page.more,
            icon: const Icon(Icons.info_outline),
            style: button,
          ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: heading),
        if (meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              meta,
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: skin.secondaryText,
              ),
            ),
          ),
        if (!wide)
          Padding(padding: const EdgeInsets.only(top: 14), child: actions),
        if (info.synopsis.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: LayoutBuilder(
              builder: (context, b) {
                final style = DefaultTextStyle.of(context).style.copyWith(
                  fontSize: 16,
                  height: 1.4,
                  color: skin.secondaryText,
                );
                final measure = TextPainter(
                  text: TextSpan(text: info.synopsis, style: style),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 3,
                )..layout(maxWidth: b.maxWidth);
                final clipped = measure.didExceedMaxLines;
                measure.dispose();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.synopsis,
                      style: style,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (clipped)
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: skin.label,
                        ),
                        onPressed: page.more,
                        child: const Text('Read more'),
                      ),
                  ],
                );
              },
            ),
          ),
        if (wide)
          Padding(padding: const EdgeInsets.only(top: 14), child: actions),
      ],
    );
  }
}
