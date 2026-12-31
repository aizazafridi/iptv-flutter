part of 'mobile_live.dart';

extension _TabletGuide on _TabletLiveState {
  double get channelWidth => (MediaQuery.sizeOf(context).width * .27).clamp(
    MediaQuery.sizeOf(context).width < 460 ? 128.0 : 168.0,
    240.0,
  );
  DateTime get endOfDay =>
      DateTime(midnight.year, midnight.month, midnight.day + 1);
  double get span => endOfDay.difference(midnight).inMinutes * 3.0;
  double offset(DateTime t) =>
      (t.difference(midnight).inSeconds / 20).clamp(0.0, span);

  Widget guideToolbar() {
    final local = MaterialLocalizations.of(context);
    final now = DateTime.now();
    return Material(
      color: context.skin.sidebar,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            TextButton.icon(
              onPressed: showCategories,
              icon: const Icon(Icons.filter_list),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  selectedLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Previous day',
              onPressed: day <= -1 ? null : () => selectDay(day - 1),
              icon: const Icon(Icons.chevron_left),
            ),
            DropdownButton<int>(
              value: day,
              underline: const SizedBox.shrink(),
              items: [
                for (int i = -1; i <= 6; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(
                      '${i == 0 ? "Today · " : ""}${local.formatShortDate(DateTime(now.year, now.month, now.day + i))}',
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) selectDay(value);
              },
            ),
            IconButton(
              tooltip: 'Next day',
              onPressed: day >= 6 ? null : () => selectDay(day + 1),
              icon: const Icon(Icons.chevron_right),
            ),
            TextButton.icon(
              icon: const Icon(Icons.schedule),
              onPressed: () => selectDay(0),
              label: const Text('Now'),
            ),
          ],
        ),
      ),
    );
  }

  Widget guideHeader(List<ContentItem> rows) {
    final noSchedule =
        p is! EpgProvider ||
        (rows.length <= missing.length &&
            rows.every((c) => missing.contains(c.id)));
    final interval = MediaQuery.textScalerOf(context).scale(14) > 18 ? 60 : 30;
    return Material(
      color: context.skin.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (noSchedule)
            Row(
              children: [
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'No program information',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => switchTab(false),
                  child: const Text('Watch TV'),
                ),
              ],
            ),
          Row(
            children: [
              SizedBox(
                width: channelWidth,
                child: const Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: Text(
                    'Channels',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              Expanded(
                child: _GuideTrack(
                  offset: timeline,
                  child: Row(
                    children: [
                      for (
                        var i = 0;
                        i < endOfDay.difference(midnight).inMinutes;
                        i += interval
                      )
                        SizedBox(
                          width: interval * 3.0,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            child: Text(
                              time(midnight.add(Duration(minutes: i))),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: context.skin.secondaryText,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget programmeRow(
    ContentItem c,
    List<EpgProgramme> all,
    bool loading,
    DateTime now,
  ) {
    final rows = onDay(all);
    final skin = context.skin;
    final failure = failedGuides.contains(c.id);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(15) * 3.3 + 28,
      child: Row(
        children: [
          SizedBox(
            width: channelWidth,
            child: channelRow(c, null, rows, fixed: true),
          ),
          Expanded(
            child: rows.isEmpty
                ? Container(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: skin.divider, width: .5),
                      ),
                    ),
                    child: loading
                        ? const Center(child: LinearProgressIndicator())
                        : Row(
                            children: [
                              Expanded(
                                child: Text(
                                  failure
                                      ? 'Guide request failed'
                                      : 'No program information',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: skin.mutedText,
                                  ),
                                ),
                              ),
                              if (failure)
                                IconButton(
                                  tooltip: 'Retry schedule',
                                  onPressed: () => retryGuide(c),
                                  icon: const Icon(Icons.refresh),
                                ),
                              IconButton(
                                tooltip: 'Play ${c.name}',
                                onPressed: () => play(c),
                                icon: const Icon(Icons.play_arrow),
                              ),
                            ],
                          ),
                  )
                : _GuideTrack(
                    offset: timeline,
                    child: SizedBox(
                      width: span,
                      child: Stack(
                        children: [
                          for (final e in rows)
                            Positioned(
                              left: offset(e.start),
                              width: offset(e.end) - offset(e.start),
                              top: 2,
                              bottom: 2,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 2),
                                child: Material(
                                  color: e.isCurrent(now)
                                      ? skin.selected
                                      : skin.secondarySurface,
                                  borderRadius: BorderRadius.circular(
                                    skin.radius(8),
                                  ),
                                  child: InkWell(
                                    onTap: () => agenda(c, [e]),
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text.rich(
                                        TextSpan(
                                          children: [
                                            if (offset(e.end) -
                                                    offset(e.start) >
                                                110)
                                              TextSpan(
                                                text:
                                                    '${time(e.start)} – ${time(e.end)}\n',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: skin.secondaryText,
                                                ),
                                              ),
                                            TextSpan(
                                              text: e.title,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                color: e.isCurrent(now)
                                                    ? skin.label
                                                    : skin.text,
                                              ),
                                            ),
                                          ],
                                        ),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (current?.id == c.id &&
                              binding.recording &&
                              day == 0)
                            Positioned(
                              left: offset(now) + 3,
                              top: 4,
                              child: IgnorePointer(
                                child: Icon(
                                  Icons.fiber_manual_record,
                                  semanticLabel: 'Recording',
                                  size: 16,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          if (day == 0)
                            Positioned(
                              left: offset(now),
                              width: 2,
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                child: ColoredBox(color: skin.accent),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
