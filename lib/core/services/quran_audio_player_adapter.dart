import 'package:audioplayers/audioplayers.dart';

/// Small adapter boundary so Quran playback sessions can be tested without
/// invoking a platform audio plugin.
abstract interface class QuranAudioPlayerAdapter {
  Stream<PlayerState> get onPlayerStateChanged;
  Stream<void> get onPlayerComplete;
  Stream<Duration> get onPositionChanged;

  void configurePositionUpdates();
  Future<void> setSource(Source source);
  Future<void> seek(Duration position);
  Future<void> setPlaybackRate(double rate);
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> dispose();
}

class AudioplayersQuranAudioPlayerAdapter implements QuranAudioPlayerAdapter {
  AudioplayersQuranAudioPlayerAdapter({AudioPlayer? player})
      : _player = player ?? AudioPlayer();

  final AudioPlayer _player;

  @override
  Stream<PlayerState> get onPlayerStateChanged => _player.onPlayerStateChanged;

  @override
  Stream<void> get onPlayerComplete => _player.onPlayerComplete;

  @override
  Stream<Duration> get onPositionChanged => _player.onPositionChanged;

  @override
  void configurePositionUpdates() {
    _player.positionUpdater = TimerPositionUpdater(
      interval: const Duration(milliseconds: 50),
      getPosition: _player.getCurrentPosition,
    );
  }

  @override
  Future<void> setSource(Source source) => _player.setSource(source);

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setPlaybackRate(double rate) => _player.setPlaybackRate(rate);

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}
