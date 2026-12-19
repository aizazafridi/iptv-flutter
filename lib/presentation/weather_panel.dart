import 'stremora_theme.dart';
import 'weather_scene_painter.dart';
import 'raincoat_weather_painter.dart';
import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/material.dart';
import '../data/weather_service.dart';

class WeatherPanel extends StatefulWidget {
  final WeatherService? service;
  final bool compact;
  const WeatherPanel({super.key, this.service, this.compact = false});
  @override
  State<WeatherPanel> createState() => _WeatherPanelState();
}

class _WeatherPanelState extends State<WeatherPanel>
    with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  late final service = widget.service ?? WeatherService();
  late Future<CurrentWeather> weather = service.load();
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 15), (_) => refresh());
  }

  void refresh() {
    if (mounted) {
      setState(() {
        weather = service.load();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      motion.stop();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.compact
      ? FutureBuilder<CurrentWeather>(
          future: weather,
          builder: (context, snapshot) {
            final w = snapshot.data;
            return Tooltip(
              message: w == null
                  ? 'Current weather'
                  : '${w.condition} \u00b7 Weather: Open-Meteo \u00b7 Location: IPWho.is',
              child: TextButton.icon(
                onPressed: refresh,
                icon: Icon(
                  w == null
                      ? Icons.cloud_outlined
                      : w.code <= 1
                      ? Icons.wb_sunny_outlined
                      : w.code >= 51
                      ? Icons.umbrella_outlined
                      : Icons.cloud_outlined,
                  size: 18,
                ),
                label: Text(
                  w == null
                      ? (snapshot.hasError
                            ? 'Weather unavailable'
                            : 'Weather\u2026')
                      : '${w.temperature.round()}\u00b0C \u00b7 ${w.city}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.skin.secondaryText,
                  ),
                ),
              ),
            );
          },
        )
      : Container(
          height: 230,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.skin.panel(0xff191d24),
            borderRadius: BorderRadius.circular(context.skin.radius(16)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Current weather',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh weather',
                    onPressed: refresh,
                    icon: const Icon(Icons.refresh, size: 17),
                  ),
                ],
              ),
              Expanded(
                child: FutureBuilder<CurrentWeather>(
                  future: weather,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: TextButton(
                          onPressed: refresh,
                          child: const Text('Weather unavailable. Retry'),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      );
                    }
                    final w = snapshot.data!;
                    if (!MediaQuery.disableAnimationsOf(context) &&
                        !motion.isAnimating) {
                      motion.repeat();
                    }
                    final raining =
                        (w.code >= 51 && w.code <= 67) ||
                        (w.code >= 80 && w.code <= 82) ||
                        w.code >= 95;
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            w.city,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: context.skin.secondaryText,
                            ),
                          ),
                          Row(
                            children: [
                              SizedBox(
                                width: 100,
                                height: 90,
                                child: Semantics(
                                  label: '${w.condition} weather illustration',
                                  child: AnimatedBuilder(
                                    animation: motion,
                                    builder: (context, _) {
                                      final phase =
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? 0.0
                                          : motion.value * 2 * math.pi;
                                      return CustomPaint(
                                        painter: raining && w.code < 95
                                            ? RaincoatWeatherPainter(phase)
                                            : WeatherScenePainter(
                                                w.code,
                                                phase,
                                              ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '${w.temperature.round()}\u00b0C',
                                style: const TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            w.condition,
                            maxLines: 1,
                            style: const TextStyle(fontSize: 13),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Feels like ${w.feelsLike.round()}\u00b0C  |  Humidity ${w.humidity}%',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.skin.mutedText,
                            ),
                          ),
                          Text(
                            'Wind ${w.wind.round()} km/h',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.skin.mutedText,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Updated ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(w.observedAt.toLocal()))} - IP location',
                            style: TextStyle(
                              fontSize: 10,
                              color: context.skin.disabledText,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Text(
                'Weather: Open-Meteo | Location: IPWho.is',
                style: TextStyle(fontSize: 9, color: context.skin.disabledText),
              ),
            ],
          ),
        );
}
