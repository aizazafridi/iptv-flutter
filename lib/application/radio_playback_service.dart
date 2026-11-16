import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import '../data/radio_repository.dart';

abstract interface class RadioAudioBackend {
  Stream<bool> get playing;
  Stream<bool> get buffering;
  Stream<String> get errors;
  Future<void> open(String url);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
}

class MediaKitRadioBackend implements RadioAudioBackend {
  final Player player = Player(
    configuration: const PlayerConfiguration(logLevel: MPVLogLevel.error),
  );
  @override
  Stream<bool> get playing => player.stream.playing;
  @override
  Stream<bool> get buffering => player.stream.buffering;
  @override
  Stream<String> get errors => player.stream.error;
  @override
  Future<void> open(String url) => player.open(
    Media(
      url,
      httpHeaders: const {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 9; AFTMM Build/PS7624) AppleWebKit/537.36 Streamora/0.1',
        'Icy-MetaData': '1',
      },
    ),
    play: true,
  );
  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> stop() => player.stop();
  @override
  Future<void> dispose() => player.dispose();
}

class AndroidRadioBackend implements RadioAudioBackend {
  static const _channel = MethodChannel('streamora/radio');
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();

  AndroidRadioBackend() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'playing':
          _playing.add(call.arguments == true);
        case 'buffering':
          _buffering.add(call.arguments == true);
        case 'error':
          _errors.add((call.arguments ?? 'Radio playback failed.').toString());
      }
    });
  }

  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Future<void> open(String url) => _channel.invokeMethod('open', {'url': url});
  @override
  Future<void> play() => _channel.invokeMethod('play');
  @override
  Future<void> pause() => _channel.invokeMethod('pause');
  @override
  Future<void> stop() => _channel.invokeMethod('stop');
  @override
  Future<void> dispose() async {
    await _channel.invokeMethod<void>('dispose');
    _channel.setMethodCallHandler(null);
    await _playing.close();
    await _buffering.close();
    await _errors.close();
  }
}

enum RadioPlaybackState {
  idle,
  connecting,
  buffering,
  playing,
  paused,
  stopped,
  reconnecting,
  error,
}

class RadioPlaybackService extends ChangeNotifier {
  static RadioPlaybackService? _shared;
  static RadioPlaybackService get instance =>
      _shared ??= RadioPlaybackService();
  static RadioPlaybackService? get existing => _shared;
  static Future<void> stopIfActive() => _shared?.stop() ?? Future.value();
  final RadioAudioBackend backend;
  final RadioRepository repository;
  final Duration connectionTimeout;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  RadioStation? station;
  RadioPlaybackState state = RadioPlaybackState.idle;
  String error = '';
  Timer? _sleep, _reconnect, _connection;
  DateTime? sleepEndsAt;
  int _generation = 0, _retry = 0, _urlIndex = 0;
  bool _intentional = false,
      _reported = false,
      _backendPlaying = false,
      _backendBuffering = false;
  Future<void> Function(RadioStation)? _onStarted;

  RadioPlaybackService({
    RadioAudioBackend? backend,
    RadioRepository? repository,
    this.connectionTimeout = const Duration(seconds: 18),
  }) : backend =
           backend ??
           (defaultTargetPlatform == TargetPlatform.android
               ? AndroidRadioBackend()
               : MediaKitRadioBackend()),
       repository = repository ?? RadioRepository.instance {
    _subscriptions.add(
      this.backend.buffering.listen((value) {
        if (station == null || _intentional) return;
        _backendBuffering = value;
        if (value && state != RadioPlaybackState.connecting) {
          _set(RadioPlaybackState.buffering);
        } else if (!value && _backendPlaying) {
          _set(RadioPlaybackState.playing);
        }
      }),
    );
    _subscriptions.add(
      this.backend.playing.listen((value) {
        if (station == null || _intentional) return;
        _backendPlaying = value;
        if (value) {
          _connection?.cancel();
          _retry = 0;
          _set(
            _backendBuffering
                ? RadioPlaybackState.buffering
                : RadioPlaybackState.playing,
          );
          if (!_reported) {
            _reported = true;
            unawaited(this.repository.reportClick(station!.id));
            final callback = _onStarted;
            if (callback != null) unawaited(callback(station!));
          }
        } else if (state == RadioPlaybackState.playing) {
          _set(RadioPlaybackState.paused);
        }
      }),
    );
    _subscriptions.add(
      this.backend.errors.listen((message) {
        if (!_intentional && station != null) _failure(message);
      }),
    );
  }

  bool get active =>
      station != null &&
      state != RadioPlaybackState.idle &&
      state != RadioPlaybackState.stopped;
  bool get playing => state == RadioPlaybackState.playing;
  Duration? get sleepRemaining => sleepEndsAt == null
      ? null
      : sleepEndsAt!.difference(DateTime.now()).isNegative
      ? Duration.zero
      : sleepEndsAt!.difference(DateTime.now());

  void _set(RadioPlaybackState value, [String message = '']) {
    state = value;
    error = message;
    notifyListeners();
  }

  void _armConnectionTimeout(int ticket) {
    _connection?.cancel();
    _connection = Timer(connectionTimeout, () {
      if (ticket == _generation &&
          station != null &&
          !playing &&
          !_intentional) {
        _failure('The station did not start in time.');
      }
    });
  }

  Future<void> _open(int ticket) async {
    final current = station;
    if (current == null || ticket != _generation) return;
    final urls = _playableUrls(current);
    if (_urlIndex >= urls.length) _urlIndex = 0;
    _armConnectionTimeout(ticket);
    try {
      await backend.open(urls[_urlIndex]).timeout(connectionTimeout);
    } catch (error) {
      if (ticket == _generation) _failure(error.toString());
    }
  }

  List<String> _playableUrls(RadioStation value) => <String>{
    if ((value.resolvedStreamUrl ?? '').isNotEmpty) value.resolvedStreamUrl!,
    if (value.streamUrl.isNotEmpty) value.streamUrl,
  }.toList();

  Future<void> play(
    RadioStation next, {
    Future<void> Function(RadioStation)? onStarted,
  }) async {
    if (station?.id == next.id && active) {
      if (!playing) await resume();
      return;
    }
    final uri = Uri.tryParse(next.playableUrl);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      station = next;
      _set(
        RadioPlaybackState.error,
        'This station has an invalid stream address.',
      );
      return;
    }
    final ticket = ++_generation;
    _reconnect?.cancel();
    _intentional = true;
    await backend.stop();
    if (ticket != _generation) return;
    station = next;
    _onStarted = onStarted;
    _retry = 0;
    _urlIndex = 0;
    _backendPlaying = false;
    _backendBuffering = false;
    _reported = false;
    _backendPlaying = false;
    _backendBuffering = false;
    _intentional = false;
    _set(RadioPlaybackState.connecting);
    await _open(ticket);
  }

  Future<void> pause() async {
    if (station == null) return;
    await backend.pause();
    _set(RadioPlaybackState.paused);
  }

  Future<void> resume() async {
    if (station == null) return;
    if (state != RadioPlaybackState.paused) {
      await retry();
      return;
    }
    final ticket = _generation;
    _set(RadioPlaybackState.connecting);
    _armConnectionTimeout(ticket);
    try {
      await backend.play().timeout(connectionTimeout);
    } catch (error) {
      if (ticket == _generation) _failure(error.toString());
    }
  }

  Future<void> toggle() => playing ? pause() : resume();

  Future<void> stop() async {
    ++_generation;
    _intentional = true;
    _reconnect?.cancel();
    _connection?.cancel();
    cancelSleepTimer();
    await backend.stop();
    station = null;
    _onStarted = null;
    _reported = false;
    _intentional = false;
    _set(RadioPlaybackState.stopped);
  }

  void _failure(String message) {
    if (state == RadioPlaybackState.reconnecting) return;
    _connection?.cancel();
    if (_retry >= 3 || station == null) {
      _set(
        RadioPlaybackState.error,
        'This station could not be played. Check the stream or try again.',
      );
      return;
    }
    final ticket = _generation;
    final urls = _playableUrls(station!);
    final useFallback = _urlIndex + 1 < urls.length;
    final delay = useFallback
        ? const Duration(milliseconds: 250)
        : Duration(seconds: 2 << _retry);
    if (useFallback) {
      _urlIndex++;
    } else {
      _urlIndex = 0;
      _retry++;
    }
    _set(RadioPlaybackState.reconnecting, 'Reconnecting…');
    _reconnect?.cancel();
    _reconnect = Timer(delay, () async {
      if (ticket != _generation || station == null) return;
      _intentional = true;
      await backend.stop();
      if (ticket != _generation || station == null) return;
      _intentional = false;
      _set(RadioPlaybackState.connecting);
      await _open(ticket);
    });
  }

  Future<void> retry() async {
    final current = station;
    final callback = _onStarted;
    if (current == null) return;
    ++_generation;
    station = null;
    await play(current, onStarted: callback);
  }

  void setSleepTimer(Duration? duration) {
    _sleep?.cancel();
    _sleep = null;
    sleepEndsAt = null;
    if (duration != null) {
      sleepEndsAt = DateTime.now().add(duration);
      _sleep = Timer(duration, () => unawaited(stop()));
    }
    notifyListeners();
  }

  void cancelSleepTimer() => setSleepTimer(null);

  void refresh() => notifyListeners();

  @override
  void dispose() {
    _sleep?.cancel();
    _reconnect?.cancel();
    _connection?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(backend.dispose());
    super.dispose();
  }
}
