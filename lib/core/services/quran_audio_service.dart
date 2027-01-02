// ============================================================================
// FILE: lib/core/services/quran_audio_service.dart
// Description: محرك التلاوة المتقن مع دعم تكرار الآيات وتكرار النطاق المركب بدقة
// التعديلات المعمارية:
// 1. تفعيل تكرار الآية الواحدة (_verseRepeatCount) داخل النطاق بالرصد الزمني الدقيق.
// 2. تدوير الآية فور وصول الصوت لنهايتها بالقفز إلى startTimeMs بدقة متناهية.
// 3. دعم تكرار النطاق المركب (_rangeRepeatCount) بعد إتمام تكرار كل آية فيه.
// 4. صمام أمان (_isSeekingRepeat) لمنع ارتداد المؤشر أو التكرار المزدوج.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'quran_ayah_timing.dart';
import 'quran_audio_request_validator.dart';
import 'quran_audio_player_adapter.dart';
import '../../features/quran/models/quran_reciter_model.dart';

enum QuranAudioPlaybackState {
  idle,
  loading,
  playing,
  paused,
  completed,
  failed,
}

/// نموذج عنصر طابور التلاوة الموحد
class AyahQueueTarget {
  final int surahNumber;
  final int ayahNumber;

  const AyahQueueTarget({
    required this.surahNumber,
    required this.ayahNumber,
  });
}

class QuranAudioService {
  QuranAudioService._({
    QuranAudioPlayerAdapter? player,
    Future<int> Function(String riwayahId)? selectedReciterIdProvider,
    Future<String> Function(int reciterId, int surahNumber)?
        localSurahPathProvider,
    Future<List<AyahTimingItem>> Function(QuranReciter reciter, int surahNumber)?
        timingProvider,
  })  : _player = player ?? AudioplayersQuranAudioPlayerAdapter(),
        _selectedReciterIdProvider = selectedReciterIdProvider,
        _localSurahPathProvider = localSurahPathProvider,
        _timingProvider = timingProvider {
    _player.configurePositionUpdates();
    _initPlayerListeners();
  }

  @visibleForTesting
  QuranAudioService.forTesting({
    required QuranAudioPlayerAdapter player,
    required Future<int> Function(String riwayahId) selectedReciterIdProvider,
    required Future<String> Function(int reciterId, int surahNumber)
        localSurahPathProvider,
    required Future<List<AyahTimingItem>> Function(
      QuranReciter reciter,
      int surahNumber,
    ) timingProvider,
  }) : this._(
          player: player,
          selectedReciterIdProvider: selectedReciterIdProvider,
          localSurahPathProvider: localSurahPathProvider,
          timingProvider: timingProvider,
        );

  static final QuranAudioService instance = QuranAudioService._();

  final QuranAudioPlayerAdapter _player;
  final Future<int> Function(String riwayahId)? _selectedReciterIdProvider;
  final Future<String> Function(int reciterId, int surahNumber)?
      _localSurahPathProvider;
  final Future<List<AyahTimingItem>> Function(
    QuranReciter reciter,
    int surahNumber,
  )? _timingProvider;

  // إشعارات الحالة التفاعلية
  final ValueNotifier<bool> isPlayingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isBufferingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<QuranAudioPlaybackState> playbackStateNotifier =
      ValueNotifier<QuranAudioPlaybackState>(QuranAudioPlaybackState.idle);
  final ValueNotifier<int?> activeSurahNotifier = ValueNotifier<int?>(null);
  final ValueNotifier<int?> activeAyahNotifier = ValueNotifier<int?>(null);

  // سرعة تشغيل الصوت
  final ValueNotifier<double> playbackRateNotifier = ValueNotifier<double>(1.0);
  double _currentPlaybackRate = 1.0;

  // إدارة المسار والتوقيتات
  int? _loadedSurah;
  int? _loadedReciterId;
  int? _loadedReciterReadId;
  int? _targetEndTimeMs;
  int _playSessionId = 0;
  final Map<String, List<AyahTimingItem>> _timingCache = {};
  StreamSubscription<PlayerState>? _playerStateSubscription;
  StreamSubscription<void>? _playerCompleteSubscription;
  StreamSubscription<Duration>? _positionSubscription;

  // صمامات أمان لإدارة الانتقال ومنع تكرار الإيقاف والوميض
  bool _isChangingTrack = false;
  bool _isStopping = false;
  bool _isSeekingRepeat = false;
  bool _isFullSurahPlayback = false;

  // إدارة النطاق والتكرار
  bool _isRangeMode = false;
  int? _rangeSurah;
  int? _rangeFromAyah;
  int? _rangeToAyah;
  int? _currentAyah;

  // إدارة طابور التلاوة المتسلسل (الجزء / الصفحة)
  List<AyahQueueTarget> _queue = [];
  int _queueIndex = 0;
  bool _isQueueMode = false;

  int _verseRepeatCount = 1;
  int _currentVerseRepeat = 1;
  int _rangeRepeatCount = 1;
  int _currentRangeRepeat = 1;

  String _activeRiwayahId = 'hafs';

  // Getters لقراءة الحالة
  bool get isPlaying => isPlayingNotifier.value;
  bool get isRangeMode => _isRangeMode;
  bool get isQueueMode => _isQueueMode;
  int? get currentSurah => activeSurahNotifier.value;
  int? get currentAyah => activeAyahNotifier.value;
  int? get rangeSurah => _rangeSurah;
  int? get rangeFromAyah => _rangeFromAyah;
  int? get rangeToAyah => _rangeToAyah;
  int get verseRepeatCount => _verseRepeatCount;
  int get rangeRepeatCount => _rangeRepeatCount;
  String get activeRiwayahId => _activeRiwayahId;
  double get playbackRate => _currentPlaybackRate;

  void _initPlayerListeners() {
    _playerStateSubscription = _player.onPlayerStateChanged.listen((state) {
      isPlayingNotifier.value = state == PlayerState.playing;
      if (state == PlayerState.playing) {
        playbackStateNotifier.value = QuranAudioPlaybackState.playing;
      } else if (state == PlayerState.paused && !_isChangingTrack) {
        playbackStateNotifier.value = QuranAudioPlaybackState.paused;
      } else if (state == PlayerState.stopped &&
          playbackStateNotifier.value != QuranAudioPlaybackState.completed &&
          playbackStateNotifier.value != QuranAudioPlaybackState.failed) {
        playbackStateNotifier.value = QuranAudioPlaybackState.idle;
      }
      if (state == PlayerState.playing ||
          state == PlayerState.paused ||
          state == PlayerState.stopped) {
        isBufferingNotifier.value = false;
      }
    });

    _playerCompleteSubscription = _player.onPlayerComplete.listen((_) {
      if (_isChangingTrack || _isStopping) return;
      _onPlaybackFinished();
    });

    _positionSubscription = _player.onPositionChanged.listen((position) {
      _checkPositionForTiming(position.inMilliseconds);
    });
  }

  void _checkPositionForTiming(int currentMs) {
    if (_isChangingTrack ||
        _isStopping ||
        _loadedSurah == null ||
        _loadedReciterReadId == null) {
      return;
    }

    final timings = _timingCache['${_loadedReciterId}_${_loadedReciterReadId}_$_loadedSurah'];
    if (timings == null || timings.isEmpty) return;

    // A queue that continues into the immediately following ayah of the same
    // surah should not seek at every boundary. Let the original MP3 play on.
    if (_isQueueMode &&
        _targetEndTimeMs != null &&
        currentMs >= _targetEndTimeMs!) {
      _advanceQueue(currentMs: currentMs, allowContinuousTransition: true);
      return;
    }

    if (_isRangeMode &&
        _rangeFromAyah != null &&
        _rangeToAyah != null &&
        _currentAyah != null) {
      _advanceRangeAt(currentMs, timings);
      // Completion clears the loaded track synchronously. Do not continue
      // into ayah-position mapping with the now-null track identity.
      if (_isChangingTrack ||
          _isStopping ||
          _isSeekingRepeat ||
          _loadedSurah == null ||
          _loadedReciterReadId == null) {
        return;
      }
    }

    // A single-ayah request ends at the supplied end boundary, never before
    // it. The previous -40ms cutoff was an intentional truncation.
    if (!_isRangeMode &&
        !_isQueueMode &&
        _targetEndTimeMs != null &&
        currentMs >= _targetEndTimeMs!) {
      _isStopping = true;
      unawaited(_player.stop());
      _handlePlaybackComplete(completed: true);
      return;
    }

    final detectedMushafAyah = QuranAyahTiming.mushafAyahAt(
      timings: timings,
      positionMs: currentMs,
      surah: _loadedSurah!,
      readId: _loadedReciterReadId!,
    );

    if (activeAyahNotifier.value != detectedMushafAyah) {
      activeAyahNotifier.value = detectedMushafAyah;
    }
    if (detectedMushafAyah != null && !_isQueueMode) {
      _currentAyah = detectedMushafAyah;
    }
  }

  void _advanceRangeAt(int currentMs, List<AyahTimingItem> timings) {
    if (_isSeekingRepeat) return;

    // Position events can skip over a very short ayah. Consume every crossed
    // boundary in order instead of assuming exactly one event per ayah.
    for (var guard = 0; guard < 300; guard++) {
      final currentAyah = _currentAyah;
      if (currentAyah == null || _rangeToAyah == null) return;

      final currentTiming = _findTimingForAyah(
        timings: timings,
        surah: _loadedSurah!,
        ayah: currentAyah,
        readId: _loadedReciterReadId!,
      );
      if (currentTiming == null || currentMs < currentTiming.endTimeMs) return;

      if (_currentVerseRepeat < _verseRepeatCount) {
        _currentVerseRepeat++;
        unawaited(_seekForRepeat(currentTiming.startTimeMs));
        return;
      }

      _currentVerseRepeat = 1;
      if (currentAyah >= _rangeToAyah!) {
        if (_currentRangeRepeat < _rangeRepeatCount) {
          _currentRangeRepeat++;
          _currentAyah = _rangeFromAyah;
          final fromTiming = _findTimingForAyah(
            timings: timings,
            surah: _loadedSurah!,
            ayah: _rangeFromAyah!,
            readId: _loadedReciterReadId!,
          );
          if (fromTiming == null) {
            _isStopping = true;
            unawaited(_player.stop());
            _handlePlaybackComplete(failed: true);
            return;
          }
          activeAyahNotifier.value = _rangeFromAyah;
          unawaited(_seekForRepeat(fromTiming.startTimeMs));
          return;
        }

        // Full-surah playback uses the MP3's natural completion event. The
        // timing table is only for verse tracking; it must not truncate the
        // recording if its final timestamp is slightly early.
        if (!_isFullSurahPlayback) {
          _isStopping = true;
          unawaited(_player.stop());
          _handlePlaybackComplete(completed: true);
        }
        return;
      }

      // No repeat is due: advance the logical verse only. The audio already
      // contains the next ayah immediately after this boundary; do not seek.
      _currentAyah = currentAyah + 1;
    }
  }

  Future<void> _seekForRepeat(int startTimeMs) async {
    _isSeekingRepeat = true;
    try {
      await _player.seek(Duration(milliseconds: startTimeMs));
    } catch (error) {
      debugPrint('QuranAudioService seek error: $error');
      _isStopping = true;
      await _player.stop();
      _handlePlaybackComplete(failed: true);
    } finally {
      _isSeekingRepeat = false;
    }
  }

  void _advanceQueue({
    int? currentMs,
    bool allowContinuousTransition = false,
  }) {
    if (_queueIndex + 1 >= _queue.length) {
      _isStopping = true;
      unawaited(_player.stop());
      _handlePlaybackComplete(completed: true);
      return;
    }

    final currentTarget = _queue[_queueIndex];
    final nextTarget = _queue[_queueIndex + 1];

    if (allowContinuousTransition &&
        currentTarget.surahNumber == nextTarget.surahNumber &&
        nextTarget.ayahNumber == currentTarget.ayahNumber + 1 &&
        _loadedSurah == nextTarget.surahNumber &&
        _loadedReciterReadId != null) {
      final timings = _timingCache['${_loadedReciterId}_${_loadedReciterReadId}_${nextTarget.surahNumber}'];
      if (timings != null) {
        final nextTiming = _findTimingForAyah(
          timings: timings,
          surah: nextTarget.surahNumber,
          ayah: nextTarget.ayahNumber,
          readId: _loadedReciterReadId!,
        );
        if (nextTiming != null) {
          _queueIndex++;
          _currentAyah = nextTarget.ayahNumber;
          activeAyahNotifier.value = nextTarget.ayahNumber;
          _targetEndTimeMs = nextTiming.endTimeMs;
          if (currentMs != null && currentMs >= nextTiming.endTimeMs) {
            _advanceQueue(
              currentMs: currentMs,
              allowContinuousTransition: true,
            );
          }
          return;
        }
      }
    }

    _queueIndex++;
    unawaited(_playAyahInternal(
      surahNumber: nextTarget.surahNumber,
      ayahNumber: nextTarget.ayahNumber,
      isStartOfFullSurah: false,
    ).then<void>((_) {}));
  }

  AyahTimingItem? _findTimingForAyah({
    required List<AyahTimingItem> timings,
    required int surah,
    required int ayah,
    required int readId,
  }) {
    return QuranAyahTiming.findForAyah(
      timings: timings,
      surah: surah,
      ayah: ayah,
      readId: readId,
    );
  }

  Future<List<AyahTimingItem>> _getOrFetchTimings({
    required QuranReciter reciter,
    required int surahNumber,
  }) async {
    final key = '${reciter.id}_${reciter.readId}_$surahNumber';
    final cachedTimings = _timingCache[key];
    if (cachedTimings != null) {
      return cachedTimings;
    }

    if (_timingProvider != null) {
      final timings = await _timingProvider!(reciter, surahNumber);
      final validated = List<AyahTimingItem>.unmodifiable(timings);
      _timingCache[key] = validated;
      return validated;
    }

    try {
      final reciterService = QuranRecitersService.instance;
      if (await reciterService.isLocalTimingAvailable(reciter, surahNumber)) {
        final localTimingPath =
            await reciterService.getLocalTimingPath(reciter.id, surahNumber);
        final localFile = File(localTimingPath);
        final decoded = json.decode(await localFile.readAsString());
        final list = QuranAyahTiming.parse(decoded);
        if (list.isNotEmpty) {
          _timingCache[key] = list;
          return list;
        }
      }
    } catch (error) {
      debugPrint('Invalid local ayah timings: $error');
    }

    try {
      final url = Uri.parse(reciter.getTimingApiUrl(surahNumber));
      final response = await http.get(url, headers: {
        'User-Agent': 'Observant-App/1.0',
      }).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final decoded = json.decode(utf8.decode(response.bodyBytes));
        final list = QuranAyahTiming.parse(decoded);
        if (list.isNotEmpty) {
          _timingCache[key] = list;
          return list;
        }
      }
    } catch (error) {
      debugPrint('Unable to load ayah timings: $error');
    }

    return const [];
  }

  Future<void> cyclePlaybackRate() async {
    const rates = [1.0, 1.25, 1.5, 0.75];
    final currentIndex = rates.indexOf(_currentPlaybackRate);
    final nextRate = rates[(currentIndex + 1) % rates.length];
    await setPlaybackRate(nextRate);
  }

  Future<void> setPlaybackRate(double rate) async {
    if (!QuranAudioRequestValidator.isValidPlaybackRate(rate)) {
      throw ArgumentError.value(
        rate,
        'rate',
        'must be finite and between 0.5 and 2.0',
      );
    }
    _currentPlaybackRate = rate;
    playbackRateNotifier.value = rate;
    try {
      await _player.setPlaybackRate(rate);
    } catch (e) {
      debugPrint('Error setting playback rate: $e');
    }
  }

  void _onPlaybackFinished() {
    if (_isQueueMode) {
      _advanceQueue();
    } else {
      _player.stop();
      _handlePlaybackComplete(completed: true);
    }
  }

  void _handlePlaybackComplete({
    bool completed = false,
    bool failed = false,
  }) {
    playbackStateNotifier.value = failed
        ? QuranAudioPlaybackState.failed
        : completed
            ? QuranAudioPlaybackState.completed
            : QuranAudioPlaybackState.idle;
    _player.stop();
    isPlayingNotifier.value = false;
    isBufferingNotifier.value = false;
    activeSurahNotifier.value = null;
    activeAyahNotifier.value = null;
    _targetEndTimeMs = null;
    _loadedSurah = null;
    _loadedReciterId = null;
    _loadedReciterReadId = null;
    _isRangeMode = false;
    _rangeSurah = null;
    _rangeFromAyah = null;
    _rangeToAyah = null;
    _currentAyah = null;
    _queue = [];
    _queueIndex = 0;
    _isQueueMode = false;
    _verseRepeatCount = 1;
    _currentVerseRepeat = 1;
    _rangeRepeatCount = 1;
    _currentRangeRepeat = 1;
    _isChangingTrack = false;
    _isStopping = false;
    _isSeekingRepeat = false;
    _isFullSurahPlayback = false;
  }

  Future<int> _getSelectedReciterId(String riwayahId) async {
    if (_selectedReciterIdProvider != null) {
      return _selectedReciterIdProvider(riwayahId);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final defaultList = QuranReciter.getCuratedRecitersForRiwayah(riwayahId);
      final defaultId = defaultList.isNotEmpty ? defaultList.first.id : 123;
      final savedId = prefs.getInt('selected_reciter_id_for_$riwayahId');
      return defaultList.any((item) => item.id == savedId) ? savedId! : defaultId;
    } catch (_) {
      return 123;
    }
  }

  Future<bool> _playAyahInternal({
    required int surahNumber,
    required int ayahNumber,
    bool isStartOfFullSurah = false,
  }) async {
    final int currentSession = ++_playSessionId;
    try {
      _isChangingTrack = true;
      playbackStateNotifier.value = QuranAudioPlaybackState.loading;
      _isStopping = false;
      _isSeekingRepeat = false;
      _currentAyah = ayahNumber;
      activeSurahNotifier.value = surahNumber;
      activeAyahNotifier.value = isStartOfFullSurah ? null : ayahNumber;
      isBufferingNotifier.value = true;

      // Pause the previous item while the next source/timing data is prepared.
      try {
        await _player.pause();
      } catch (_) {
        // Pausing an initially empty player is platform-dependent; continue.
      }
      if (currentSession != _playSessionId) return false;

      final reciterId = await _getSelectedReciterId(_activeRiwayahId);
      if (currentSession != _playSessionId) return false;
      final reciter = QuranReciter.findReciterById(reciterId, _activeRiwayahId);

      final timings = await _getOrFetchTimings(
        reciter: reciter,
        surahNumber: surahNumber,
      );
      if (currentSession != _playSessionId) return false;

      AyahTimingItem? startTiming;
      AyahTimingItem? endTiming;

      if (!isStartOfFullSurah) {
        if (timings.isEmpty) {
          throw StateError(
            'لا تتوفر توقيتات صالحة للآيات المطلوبة؛ أُوقف التشغيل بدلاً من تشغيل موضع غير صحيح.',
          );
        }

        startTiming = _findTimingForAyah(
          timings: timings,
          surah: surahNumber,
          ayah: ayahNumber,
          readId: reciter.readId,
        );
        if (startTiming == null) {
          throw StateError('لا يوجد توقيت موثوق للآية $surahNumber:$ayahNumber.');
        }

        final rangeToAyah = _rangeToAyah;
        if (_isRangeMode && rangeToAyah != null) {
          endTiming = _findTimingForAyah(
            timings: timings,
            surah: surahNumber,
            ayah: rangeToAyah,
            readId: reciter.readId,
          );
          if (endTiming == null) {
            throw StateError('لا يوجد توقيت موثوق لنهاية النطاق المحدد.');
          }

          if (!QuranAyahTiming.coversAyahRange(
            timings: timings,
            surah: surahNumber,
            fromAyah: ayahNumber,
            toAyah: rangeToAyah,
            readId: reciter.readId,
          )) {
            throw StateError('توقيت آية واحدة أو أكثر داخل النطاق غير متوفر.');
          }
        }
      }

      final localPath = _localSurahPathProvider != null
          ? await _localSurahPathProvider!(reciter.id, surahNumber)
          : await QuranRecitersService.instance.getLocalSurahPath(
              reciter.id,
              surahNumber,
            );
      if (currentSession != _playSessionId) return false;
      final localFile = File(localPath);
      final bool hasLocalSurah = _localSurahPathProvider != null
          ? localFile.existsSync() && localFile.lengthSync() > 10000
          : await QuranRecitersService.instance.isSurahDownloaded(
              reciter.id,
              surahNumber,
            );

      if (_loadedSurah != surahNumber || _loadedReciterId != reciter.id || _loadedReciterReadId != reciter.readId) {
        if (hasLocalSurah) {
          await _player.setSource(DeviceFileSource(localPath));
        } else {
          await _player.setSource(UrlSource(reciter.getSurahAudioUrl(surahNumber)));
        }
        if (currentSession != _playSessionId) return false;
        _loadedSurah = surahNumber;
        _loadedReciterId = reciter.id;
        _loadedReciterReadId = reciter.readId;
      }

      if (isStartOfFullSurah) {
        // The complete recording is the authority for its own final sample.
        // Timings are used only for highlighting, not to truncate the MP3.
        _targetEndTimeMs = null;
        await _player.seek(Duration.zero);
      } else if (_isRangeMode && endTiming != null) {
        _targetEndTimeMs = endTiming.endTimeMs;
        await _player.seek(Duration(milliseconds: startTiming!.startTimeMs));
      } else if (startTiming != null) {
        _targetEndTimeMs = startTiming.endTimeMs;
        await _player.seek(Duration(milliseconds: startTiming.startTimeMs));
      }

      if (currentSession != _playSessionId) return false;
      await _player.setPlaybackRate(_currentPlaybackRate);
      await _player.resume();
      isPlayingNotifier.value = true;
      playbackStateNotifier.value = QuranAudioPlaybackState.playing;
      isBufferingNotifier.value = false;
      return true;
    } catch (error) {
      debugPrint('QuranAudioService error: $error');
      if (currentSession == _playSessionId) {
        isBufferingNotifier.value = false;
        _handlePlaybackComplete(failed: true);
      }
      return false;
    } finally {
      if (currentSession == _playSessionId) {
        _isChangingTrack = false;
      }
    }
  }

  Future<bool> playAyah({
    required int surahNumber,
    required int ayahNumber,
    required String riwayahId,
  }) async {
    if (!QuranAudioRequestValidator.isValidAyahRequest(
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
    )) return false;
    _activeRiwayahId = riwayahId;
    _isRangeMode = false;
    _isFullSurahPlayback = false;
    _isQueueMode = false;
    _queue = [];
    _rangeSurah = surahNumber;
    _rangeFromAyah = ayahNumber;
    _rangeToAyah = ayahNumber;
    _currentAyah = ayahNumber;
    _verseRepeatCount = 1;
    _currentVerseRepeat = 1;
    _rangeRepeatCount = 1;
    _currentRangeRepeat = 1;
    _isSeekingRepeat = false;

    return _playAyahInternal(
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      isStartOfFullSurah: false,
    );
  }

  /// تشغيل طابور متسلسل عابر للسور (لتلاوة كامل الجزء أو كامل الصفحة)
  Future<bool> playAyahQueue({
    required List<AyahQueueTarget> queue,
    required String riwayahId,
    int startIndex = 0,
  }) async {
    if (!QuranAudioRequestValidator.isValidQueue(
      queueLength: queue.length,
      startIndex: startIndex,
      hasInvalidTarget: queue.any((target) =>
          !QuranAudioRequestValidator.isValidAyahRequest(
            surahNumber: target.surahNumber,
            ayahNumber: target.ayahNumber,
          )),
    )) return false;

    _activeRiwayahId = riwayahId;
    _isRangeMode = false;
    _isFullSurahPlayback = false;
    _isQueueMode = true;
    _queue = queue;
    _queueIndex = startIndex;
    _verseRepeatCount = 1;
    _currentVerseRepeat = 1;
    _rangeRepeatCount = 1;
    _currentRangeRepeat = 1;
    _isSeekingRepeat = false;

    final target = _queue[_queueIndex];
    return _playAyahInternal(
      surahNumber: target.surahNumber,
      ayahNumber: target.ayahNumber,
      isStartOfFullSurah: false,
    );
  }

  Future<bool> playRange({
    required int surahNumber,
    required int fromAyah,
    required int toAyah,
    required String riwayahId,
    int verseRepeatCount = 1,
    int rangeRepeatCount = 1,
    bool isStartOfFullSurah = false,
  }) async {
    if (!QuranAudioRequestValidator.isValidRange(
      surahNumber: surahNumber,
      fromAyah: fromAyah,
      toAyah: toAyah,
      verseRepeatCount: verseRepeatCount,
      rangeRepeatCount: rangeRepeatCount,
      isStartOfFullSurah: isStartOfFullSurah,
    )) return false;
    _activeRiwayahId = riwayahId;
    _isRangeMode = true;
    _isFullSurahPlayback = isStartOfFullSurah;
    _isQueueMode = false;
    _queue = [];
    _rangeSurah = surahNumber;
    _rangeFromAyah = fromAyah;
    _rangeToAyah = toAyah;
    _currentAyah = fromAyah;
    _verseRepeatCount = verseRepeatCount > 0 ? verseRepeatCount : 1;
    _currentVerseRepeat = 1;
    _rangeRepeatCount = rangeRepeatCount > 0 ? rangeRepeatCount : 1;
    _currentRangeRepeat = 1;
    _isSeekingRepeat = false;

    return _playAyahInternal(
      surahNumber: surahNumber,
      ayahNumber: fromAyah,
      isStartOfFullSurah: isStartOfFullSurah,
    );
  }

  Future<bool> playFullSurah({
    required int surahNumber,
    required int totalVerses,
    required String riwayahId,
  }) async {
    if (!QuranAudioRequestValidator.isValidAyahRequest(
      surahNumber: surahNumber,
      ayahNumber: totalVerses,
    )) return false;
    return playRange(
      surahNumber: surahNumber,
      fromAyah: 1,
      toAyah: totalVerses,
      riwayahId: riwayahId,
      verseRepeatCount: 1,
      rangeRepeatCount: 1,
      isStartOfFullSurah: true,
    );
  }

  Future<int?> playNextAyah({int maxVersesInSurah = 286}) async {
    if (_isQueueMode) {
      if (_queueIndex + 1 < _queue.length) {
        _queueIndex++;
        final nextTarget = _queue[_queueIndex];
        final started = await _playAyahInternal(
          surahNumber: nextTarget.surahNumber,
          ayahNumber: nextTarget.ayahNumber,
          isStartOfFullSurah: false,
        );
        return started ? nextTarget.ayahNumber : null;
      }
      return null;
    }

    if (_currentAyah == null || _rangeSurah == null) return null;
    final targetAyah = _currentAyah! + 1;
    if (targetAyah > maxVersesInSurah) return null;

    _currentVerseRepeat = 1;
    final started = await _playAyahInternal(
      surahNumber: _rangeSurah!,
      ayahNumber: targetAyah,
      isStartOfFullSurah: false,
    );
    return started ? targetAyah : null;
  }

  Future<int?> playPreviousAyah() async {
    if (_isQueueMode) {
      if (_queueIndex - 1 >= 0) {
        _queueIndex--;
        final prevTarget = _queue[_queueIndex];
        final started = await _playAyahInternal(
          surahNumber: prevTarget.surahNumber,
          ayahNumber: prevTarget.ayahNumber,
          isStartOfFullSurah: false,
        );
        return started ? prevTarget.ayahNumber : null;
      }
      return null;
    }

    if (_currentAyah == null || _rangeSurah == null) return null;
    final targetAyah = _currentAyah! - 1;
    if (targetAyah < 1) return null;

    _currentVerseRepeat = 1;
    final started = await _playAyahInternal(
      surahNumber: _rangeSurah!,
      ayahNumber: targetAyah,
      isStartOfFullSurah: false,
    );
    return started ? targetAyah : null;
  }

  Future<void> togglePlayPause() async {
    if (isPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> pause() async {
    await _player.pause();
    isPlayingNotifier.value = false;
    playbackStateNotifier.value = QuranAudioPlaybackState.paused;
  }

  Future<void> resume() async {
    await _player.resume();
    isPlayingNotifier.value = true;
    playbackStateNotifier.value = QuranAudioPlaybackState.playing;
  }

  Future<void> stop() async {
    ++_playSessionId;
    _isStopping = true;
    await _player.stop();
    _loadedSurah = null;
    _loadedReciterReadId = null;
    _targetEndTimeMs = null;
    _handlePlaybackComplete();
  }

  void dispose() {
    unawaited(_playerStateSubscription?.cancel());
    unawaited(_playerCompleteSubscription?.cancel());
    unawaited(_positionSubscription?.cancel());
    _player.dispose();
    isPlayingNotifier.dispose();
    isBufferingNotifier.dispose();
    activeSurahNotifier.dispose();
    activeAyahNotifier.dispose();
    playbackRateNotifier.dispose();
    playbackStateNotifier.dispose();
  }
}
