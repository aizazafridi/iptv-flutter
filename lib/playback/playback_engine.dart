import 'package:flutter/widgets.dart';
import '../domain/models.dart';

/// Changing the video library never requires changes to provider integrations.
abstract interface class PlaybackEngine {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<bool> get playing;
  Stream<String> get errors;
  Stream<List<SubtitleOption>> get subtitles;
  Future<void> selectSubtitle(String id);
  Future<void> addSubtitle(Uri uri);
  Future<void> open(PlaybackSource source);
  Future<void> togglePause();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> stop();
  Future<void> dispose();
  Widget surface();
}

/// Players that can request a saved position before the first frame.
abstract interface class ResumePlaybackEngine {
  Future<void> openAt(PlaybackSource source, Duration position);
}

/// Bitmap subtitles need a native video compositor, not a Flutter text surface.
abstract interface class NativeLiveSubtitles {
  bool get supportsDvbSubtitles;
}

/// Optional playback-buffer progress; independent of the complete file size.
abstract interface class BufferingPlaybackEngine {
  Stream<bool> get buffering;
  Stream<double> get bufferingPercentage;
}

/// End-of-media notification, separate from pausing or buffering.
abstract interface class CompletionPlaybackEngine {
  Stream<bool> get completed;
}

/// Optional audio routing for independent simultaneous players.
abstract interface class AudioPlaybackEngine {
  Future<void> setVolume(double volume);
}

/// Optional real audio-track discovery; independent of volume routing.
abstract interface class AudioTrackPlaybackEngine {
  Stream<List<SubtitleOption>> get audioTracks;
  List<SubtitleOption> get currentAudioTracks;
  String get selectedAudioTrack;
  Future<void> selectAudioTrack(String id);
}
