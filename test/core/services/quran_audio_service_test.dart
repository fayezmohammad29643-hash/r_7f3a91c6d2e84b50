import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/services/quran_audio_player_adapter.dart';
import 'package:observant/core/services/quran_audio_service.dart';
import 'package:observant/core/services/quran_ayah_timing.dart';
import 'package:observant/features/quran/models/quran_reciter_model.dart';

class FakeQuranAudioPlayerAdapter implements QuranAudioPlayerAdapter {
  final StreamController<PlayerState> _state =
      StreamController<PlayerState>.broadcast();
  final StreamController<void> _complete = StreamController<void>.broadcast();
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();

  final List<Source> sources = [];
  final List<Duration> seeks = [];
  final List<double> playbackRates = [];
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  bool configured = false;

  bool get hasStateListener => _state.hasListener;
  bool get hasCompleteListener => _complete.hasListener;
  bool get hasPositionListener => _position.hasListener;

  @override
  Stream<PlayerState> get onPlayerStateChanged => _state.stream;

  @override
  Stream<void> get onPlayerComplete => _complete.stream;

  @override
  Stream<Duration> get onPositionChanged => _position.stream;

  @override
  void configurePositionUpdates() => configured = true;

  @override
  Future<void> setSource(Source source) async {
    sources.add(source);
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    playbackRates.add(rate);
  }

  @override
  Future<void> pause() async {
    pauseCount++;
    _state.add(PlayerState.paused);
  }

  @override
  Future<void> resume() async {
    resumeCount++;
    _state.add(PlayerState.playing);
  }

  @override
  Future<void> stop() async {
    stopCount++;
    _state.add(PlayerState.stopped);
  }

  void emitPosition(int milliseconds) {
    _position.add(Duration(milliseconds: milliseconds));
  }

  void emitComplete() {
    _complete.add(null);
  }

  @override
  Future<void> dispose() async {
    await _state.close();
    await _complete.close();
    await _position.close();
  }
}

const _reciter = QuranReciter(
  id: 123,
  readId: 123,
  rawName: 'Test reciter',
  cleanName: 'Test reciter',
  rawiName: 'Hafs',
  recitationTypeName: 'Murattal',
  serverUrl: 'https://audio.example.test/reciter',
);

List<AyahTimingItem> _timingsFor(int surahNumber) => [
      const AyahTimingItem(ayah: 1, startTimeMs: 0, endTimeMs: 1000),
      const AyahTimingItem(ayah: 2, startTimeMs: 1000, endTimeMs: 2000),
    ];

QuranAudioService _createService(
  FakeQuranAudioPlayerAdapter player, {
  Future<List<AyahTimingItem>> Function(QuranReciter reciter, int surahNumber)?
      timingProvider,
  Future<int> Function(String riwayahId)? selectedReciterIdProvider,
}) {
  return QuranAudioService.forTesting(
    player: player,
    selectedReciterIdProvider:
        selectedReciterIdProvider ?? (_) async => _reciter.id,
    localSurahPathProvider: (_, __) async =>
        '/nonexistent/quran-test-recitation.mp3',
    timingProvider: timingProvider ?? (reciter, surah) async => _timingsFor(surah),
  );
}

Future<void> _disposeService(QuranAudioService service) async {
  service.dispose();
  await Future<void>.delayed(Duration.zero);
}

void main() {
  group('QuranAudioService playback sessions', () {
    late FakeQuranAudioPlayerAdapter player;
    late QuranAudioService service;

    setUp(() {
      player = FakeQuranAudioPlayerAdapter();
      service = _createService(player);
    });

    tearDown(() async {
      await _disposeService(service);
    });

    test('starts a valid ayah from its exact timing boundary', () async {
      final started = await service.playAyah(
        surahNumber: 2,
        ayahNumber: 1,
        riwayahId: 'hafs',
      );

      expect(started, isTrue);
      expect(player.configured, isTrue);
      expect(player.sources, hasLength(1));
      expect(player.sources.single, isA<UrlSource>());
      expect(player.seeks, [Duration.zero]);
      expect(player.resumeCount, 1);
      expect(service.currentSurah, 2);
      expect(service.currentAyah, 1);
    });

    test('does not start an ayah when its timing is unavailable', () async {
      await _disposeService(service);
      player = FakeQuranAudioPlayerAdapter();
      service = _createService(player, timingProvider: (_, __) async => []);

      final started = await service.playAyah(
        surahNumber: 2,
        ayahNumber: 1,
        riwayahId: 'hafs',
      );

      expect(started, isFalse);
      expect(player.sources, isEmpty);
      expect(player.resumeCount, 0);
      expect(service.isPlaying, isFalse);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.failed,
      );
    });

    test('a newer request invalidates an older request still loading timing', () async {
      final firstTiming = Completer<List<AyahTimingItem>>();
      final firstTimingRequested = Completer<void>();
      var timingCalls = 0;
      await _disposeService(service);
      player = FakeQuranAudioPlayerAdapter();
      service = _createService(
        player,
        timingProvider: (_, __) {
          timingCalls++;
          if (timingCalls == 1) {
            firstTimingRequested.complete();
            return firstTiming.future;
          }
          return Future.value(_timingsFor(2));
        },
      );

      final oldRequest = service.playAyah(
        surahNumber: 2,
        ayahNumber: 1,
        riwayahId: 'hafs',
      );
      await firstTimingRequested.future.timeout(const Duration(seconds: 2));

      final newRequest = service.playAyah(
        surahNumber: 2,
        ayahNumber: 2,
        riwayahId: 'hafs',
      );
      expect(await newRequest, isTrue);

      firstTiming.complete(_timingsFor(2));
      expect(await oldRequest, isFalse);
      expect(player.sources, hasLength(1));
      expect(service.currentAyah, 2);
    });

    test('continues a contiguous same-surah queue without reloading audio', () async {
      final started = await service.playAyahQueue(
        queue: const [
          AyahQueueTarget(surahNumber: 2, ayahNumber: 1),
          AyahQueueTarget(surahNumber: 2, ayahNumber: 2),
        ],
        riwayahId: 'hafs',
      );

      expect(started, isTrue);
      expect(player.sources, hasLength(1));

      player.emitPosition(1000);
      await Future<void>.delayed(Duration.zero);

      expect(service.currentAyah, 2);
      expect(player.sources, hasLength(1));

      player.emitPosition(2000);
      await Future<void>.delayed(Duration.zero);
      expect(service.currentSurah, isNull);
    });

    test('crosses to another surah after the current track completes', () async {
      final started = await service.playAyahQueue(
        queue: const [
          AyahQueueTarget(surahNumber: 2, ayahNumber: 1),
          AyahQueueTarget(surahNumber: 3, ayahNumber: 1),
        ],
        riwayahId: 'hafs',
      );

      expect(started, isTrue);
      player.emitComplete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(player.sources, hasLength(2));
      expect(service.currentSurah, 3);
      expect(service.currentAyah, 1);
    });

    test('repeats an ayah and then stops at the requested range end', () async {
      final started = await service.playRange(
        surahNumber: 2,
        fromAyah: 1,
        toAyah: 2,
        riwayahId: 'hafs',
        verseRepeatCount: 2,
      );

      expect(started, isTrue);
      player.emitPosition(1000);
      await Future<void>.delayed(Duration.zero);
      expect(player.seeks, [Duration.zero, Duration.zero]);

      player.emitPosition(1000);
      await Future<void>.delayed(Duration.zero);
      expect(service.currentAyah, 2);

      player.emitPosition(2000);
      await Future<void>.delayed(Duration.zero);
      expect(service.currentSurah, 2);
      expect(player.seeks, [
        Duration.zero,
        Duration.zero,
        const Duration(milliseconds: 1000),
      ]);

      player.emitPosition(2000);
      await Future<void>.delayed(Duration.zero);
      expect(service.currentSurah, isNull);
    });

    test('full-surah playback waits for natural player completion', () async {
      final started = await service.playFullSurah(
        surahNumber: 2,
        totalVerses: 2,
        riwayahId: 'hafs',
      );

      expect(started, isTrue);
      player.emitPosition(2000);
      await Future<void>.delayed(Duration.zero);

      expect(service.currentSurah, 2);
      expect(player.stopCount, 0);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.playing,
      );

      player.emitComplete();
      await Future<void>.delayed(Duration.zero);
      expect(service.currentSurah, isNull);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.completed,
      );
    });

    test('rejects invalid queue indices and playback rates at service boundary', () async {
      final invalidQueue = await service.playAyahQueue(
        queue: const [
          AyahQueueTarget(surahNumber: 2, ayahNumber: 1),
        ],
        riwayahId: 'hafs',
        startIndex: 1,
      );
      expect(invalidQueue, isFalse);
      expect(player.sources, isEmpty);

      await expectLater(
        service.setPlaybackRate(2.1),
        throwsArgumentError,
      );
      await service.setPlaybackRate(1.25);
      expect(player.playbackRates, [1.25]);
    });

    test('cancels all player event subscriptions on dispose', () async {
      expect(player.hasStateListener, isTrue);
      expect(player.hasCompleteListener, isTrue);
      expect(player.hasPositionListener, isTrue);

      await _disposeService(service);

      expect(player.hasStateListener, isFalse);
      expect(player.hasCompleteListener, isFalse);
      expect(player.hasPositionListener, isFalse);
      service = _createService(FakeQuranAudioPlayerAdapter());
    });
    test('keeps player notifiers synchronized through pause, resume and stop', () async {
      expect(
        await service.playAyah(
          surahNumber: 2,
          ayahNumber: 1,
          riwayahId: 'hafs',
        ),
        isTrue,
      );
      expect(service.isPlaying, isTrue);
      expect(service.isBufferingNotifier.value, isFalse);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.playing,
      );

      await service.pause();
      expect(service.isPlaying, isFalse);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.paused,
      );

      await service.resume();
      expect(service.isPlaying, isTrue);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.playing,
      );

      await service.stop();
      expect(service.isPlaying, isFalse);
      expect(
        service.playbackStateNotifier.value,
        QuranAudioPlaybackState.idle,
      );
      expect(service.isBufferingNotifier.value, isFalse);
      expect(service.currentSurah, isNull);
      expect(service.currentAyah, isNull);
    });
  });
}
