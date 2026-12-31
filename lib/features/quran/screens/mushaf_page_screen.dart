// FILE: lib/features/quran/screens/mushaf_page_screen.dart
// Description: قارئ المصحف الشريف مع معالجة شاملة ودقيقة للتنقل العامودي
// والمزامنة المتبادلة بين الوضعين الأفقي والعامودي والبحث وفهرس الصفحات
// ============================================================================

import 'dart:async';
import 'dart:developer' as developer;
import '../../../core/diagnostics/quran_horizontal_benchmark.dart';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/database/ayah_mapping_service.dart';
import '../../../core/database/quran_reading_state.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../../core/services/quran_audio_service.dart';
import '../../../core/theme/app_text_scaler.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_page_layout_model.dart';
import '../models/quran_surah_index.dart';
import '../widgets/ayah_attachments_dialog.dart';
import 'mushaf_settings_screen.dart';

/// رسام الشريط المتجهي النحيف للعلامات المرجعية
class _BookmarkRibbonPainter extends CustomPainter {
  final Color color;

  const _BookmarkRibbonPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final w = size.width;
    final h = size.height;
    final notchDepth = h * 0.28;

    final path = Path();
    path.moveTo(1.0, 0.0);
    path.lineTo(w - 1.0, 0.0);
    path.quadraticBezierTo(w, 0.0, w, 1.0);
    path.lineTo(w, h);
    path.lineTo(w / 2, h - notchDepth);
    path.lineTo(0.0, h);
    path.lineTo(0.0, 1.0);
    path.quadraticBezierTo(0.0, 0.0, 1.0, 0.0);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BookmarkRibbonPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

/// فيزياء تقليب فائقة الخفة والاستجابة للمصحف الأفقي (عتبة 10% ونفضة سريعة)
class SnappyMushafScrollPhysics extends ScrollPhysics {
  final int? anchorIndex;

  /// Reads a stable page index that is updated only at drag start/scroll end.
  /// PageView.onPageChanged can fire mid-drag when the viewport centre crosses
  /// a page boundary, so the selected page must not become the snap anchor yet.
  final int Function()? anchorIndexProvider;

  const SnappyMushafScrollPhysics({
    super.parent,
    this.anchorIndex,
    this.anchorIndexProvider,
  });

  @override
  SnappyMushafScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SnappyMushafScrollPhysics(
      parent: buildParent(ancestor),
      anchorIndex: anchorIndex,
      anchorIndexProvider: anchorIndexProvider,
    );
  }

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }

    final Tolerance tolerance = toleranceFor(position);
    final double page = position.pixels / position.viewportDimension;
    double targetPage;

    // 1. إذا كانت هناك سرعة نفضة أصبع ولو خفيفة (Flick)
    if (velocity < -80.0) {
      targetPage = page.floorToDouble();
    } else if (velocity > 80.0) {
      targetPage = page.ceilToDouble();
    } else {
      // 2. At low velocity, compare against the page where this drag began.
      // Keep that anchor stable until the scroll settles; the centred page can
      // change before the user's finger is lifted.
      final resolvedAnchorIndex = anchorIndexProvider?.call() ?? anchorIndex;
      if (resolvedAnchorIndex != null) {
        final double delta = page - resolvedAnchorIndex;
        if (delta >= 0.10) {
          targetPage = (resolvedAnchorIndex + (delta <= 1.0 ? 1 : delta.ceil())).toDouble();
        } else if (delta <= -0.10) {
          targetPage = (resolvedAnchorIndex - (delta >= -1.0 ? 1 : (-delta).ceil())).toDouble();
        } else {
          targetPage = resolvedAnchorIndex.toDouble();
        }
      } else {
        final double fraction = page - page.floorToDouble();
        targetPage = fraction >= 0.10 ? page.ceilToDouble() : page.floorToDouble();
      }
    }

    final double maxPage = position.maxScrollExtent / position.viewportDimension;
    targetPage = targetPage.clamp(0.0, maxPage);

    final double targetPixels = targetPage * position.viewportDimension;
    if (targetPixels != position.pixels) {
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        targetPixels,
        velocity,
        tolerance: tolerance,
      );
    }
    return null;
  }
}

class MushafPageScreen extends StatefulWidget {
  final int? initialSurahNumber;
  final int? initialPage;
  final int? initialAyahNumber;
  final String? initialNotice;
  final DynamicQuranIndex dynamicIndex;

  const MushafPageScreen({
    super.key,
    this.initialSurahNumber,
    this.initialPage,
    this.initialAyahNumber,
    this.initialNotice,
    required this.dynamicIndex,
  });

  @override
  State<MushafPageScreen> createState() => _MushafPageScreenState();
}

class _MushafPageScreenState extends State<MushafPageScreen>
    with WidgetsBindingObserver {
  static const double _kMushafLineWidth = 327.0;
  static const double _kMushafLineHeight = 26.0;
  static const double _kHorizontalQuranFontSize = 14.0;
  static const double _kHorizontalAyahMarkerScale = 1.16;
  static const double _kHorizontalSafeLineWidth = _kMushafLineWidth - 8.0;
  // يبدأ استثناء نهايات السور القصيرة من سورة النبأ إلى سورة الناس.
  static const int _kFirstShortSurahNumber = 78;

  // نعيد استخدام قياسات الكلمات عند إعادة بناء الصفحة أثناء التلاوة.
  final Map<String, double> _horizontalTokenWidthCache = {};

  late final PageController _horizontalPageController;
  late final PageController _verticalSurahsPageController;
  // Stable drag anchor; unlike _currentPageNumber, this is not changed by
  // PageView.onPageChanged while the finger is still moving.
  late int _horizontalSnapAnchorIndex;

  late int _currentSurahNumber;
  late DynamicSurahItem _currentSurahMeta;
  late int _currentPageNumber;
  late int _currentAyahNumber;
  int? _currentJuzNumber;

  // هدف التمرير الرأسي المؤجل لضمان دقة التنقل في الوضع العامودي
  int? _pendingScrollTargetAyah;
  bool? _lastKnownIsHorizontal;

  final Map<int, List<AyahItem>> _surahsAyatCache = {};
  // الاحتفاظ بمستقبل واحد لكل سورة يمنع تكرار استعلام SQLite عند إعادة بناء الواجهة.
  final Map<int, Future<List<AyahItem>>> _surahAyahFutures = {};
  final Map<int, ScrollController> _surahScrollControllers = {};
  final Map<String, List<QuranPageCanvasItem>> _horizontalCanvasCache = {};
  // نخزن العمليات الجارية فقط؛ بعد اكتمالها تبقى البيانات في الكاش المحدود أعلاه.
  final Map<String, Future<List<QuranPageCanvasItem>>> _horizontalCanvasInFlight = {};
  // تحديث مؤشرات الشريط العلوي دون إعادة بناء شجرة نص السورة كاملة.
  final ValueNotifier<int> _readingPositionRevision = ValueNotifier<int>(0);

  final Set<String> _activeBookmarks = {};
  Timer? _readingPositionSaveDebounce;
  int _positionLookupGeneration = 0;
  bool _isExplicitExit = false;

  // مفاتيح مركبة فريدة ("${surah}_${ayah}") لحل مشكلة اختلاط السور جذرياً
  final Map<String, GlobalKey> _ayahKeys = {};
  final Map<String, TapGestureRecognizer> _textRecognizers = {};
  final Map<String, TapGestureRecognizer> _markerRecognizers = {};

  Timer? _longPressTimer;
  Timer? _singleTapTimer;
  int? _lastTappedSurahNumber;
  int? _lastTappedAyahNumber;
  DateTime _lastTapTime = DateTime.now();
  bool _longPressTriggered = false;

  int? _lastManuallyTappedAyah;
  DateTime? _lastManuallyTappedTime;

  // إدارة حالات شريط التلاوة المدمج
  bool _isSpeedScrubberActive = false;
  bool _isRangeActive = false;
  bool _isCapsuleManuallyShown = false;

  // متحكمات ونطاقات كبسولة النطاق المدمجة
  late TextEditingController _rangeFromController;
  late TextEditingController _rangeToController;
  late FocusNode _rangeFromFocusNode;
  late FocusNode _rangeToFocusNode;
  int _rangeFromAyah = 1;
  int _rangeToAyah = 1;
  int _rangeVerseRepeat = 1;
  int _rangeRangeRepeat = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.initialPage != null) {
      _currentPageNumber = widget.initialPage!;
      final found = widget.dynamicIndex.getSurahForPage(widget.initialPage!);
      _currentSurahMeta = found ?? widget.dynamicIndex.surahs.first;
      _currentSurahNumber = _currentSurahMeta.number;
    } else if (widget.initialSurahNumber != null) {
      _currentSurahMeta = widget.dynamicIndex.surahs.firstWhere(
        (s) => s.number == widget.initialSurahNumber,
        orElse: () => widget.dynamicIndex.surahs.first,
      );
      _currentSurahNumber = _currentSurahMeta.number;
      _currentPageNumber = _currentSurahMeta.startPage;
    } else {
      _currentSurahMeta = widget.dynamicIndex.surahs.first;
      _currentSurahNumber = _currentSurahMeta.number;
      _currentPageNumber = _currentSurahMeta.startPage;
    }

    _currentAyahNumber = widget.initialAyahNumber ?? 1;
    _currentJuzNumber = null;
    _horizontalSnapAnchorIndex = _currentPageNumber - 1;

    _horizontalPageController = PageController(
      initialPage: (_currentPageNumber - 1).clamp(0, widget.dynamicIndex.totalPages - 1),
    );
    _verticalSurahsPageController = PageController(
      initialPage: _currentSurahNumber - 1,
    );

    _rangeFromAyah = 1;
    _rangeToAyah = _currentSurahMeta.versesCount;
    _rangeFromController = TextEditingController(text: '1');
    _rangeToController = TextEditingController(text: _rangeToAyah.toString());
    _rangeFromFocusNode = FocusNode();
    _rangeToFocusNode = FocusNode();

    _rangeFromFocusNode.addListener(() {
      if (_rangeFromFocusNode.hasFocus) {
        _rangeFromController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _rangeFromController.text.length,
        );
      } else {
        _sanitizeRangeFields();
      }
    });

    _rangeToFocusNode.addListener(() {
      if (_rangeToFocusNode.hasFocus) {
        _rangeToController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _rangeToController.text.length,
        );
      } else {
        _sanitizeRangeFields();
      }
    });

    QuranAudioService.instance.activeAyahNotifier.addListener(_onActiveAyahChanged);
    _loadSavedBookmarks();
    unawaited(_resolveInitialReadingPosition());

    _triggerPrefetchForSurroundings(_currentPageNumber);
    if (widget.initialNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.initialNotice!)),
        );
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.read<SettingsProvider>().isHorizontalMushaf) return;
      QuranLayoutService.instance.prioritizePageForHorizontal(
        riwayahId: QuranDbService.instance.activeRiwayah.id,
        pageNumber: _currentPageNumber,
      );
    });

    // تحديد هدف التمرير الرأسي بدقة من اللحظة الأولى
    if (widget.initialAyahNumber != null) {
      _pendingScrollTargetAyah = widget.initialAyahNumber;
    } else if (widget.initialPage != null) {
      _resolveFirstAyahOfPageAndSetTarget(_currentSurahNumber, widget.initialPage!);
    }
  }

  /// جلب آيات السورة بمهمة واحدة مشتركة بين العرض والتمرير الأولي.
  /// يبقى الـ Future ثابتاً للسورة، فلا يعيد FutureBuilder بدء الطلب عند كل rebuild.
  Future<List<AyahItem>> _getSurahAyahsFuture(int surahNumber) {
    return _surahAyahFutures.putIfAbsent(surahNumber, () async {
      final cached = _surahsAyatCache[surahNumber];
      if (cached != null) return cached;

      try {
        final ayahs = await QuranDbService.instance.getAyahsBySurah(surahNumber);
        _surahsAyatCache[surahNumber] = ayahs;
        return ayahs;
      } catch (_) {
        // لا نحتفظ بطلب فاشل حتى يمكن إعادة المحاولة إذا أعيد بناء السورة.
        _surahAyahFutures.remove(surahNumber);
        rethrow;
      }
    });
  }

  /// جلب آيات الصفحة وتجهيز تخطيطها مع منع تكرار العمل للصفحة نفسها.
  Future<List<QuranPageCanvasItem>> _getHorizontalCanvasItems({
    required int pageNumber,
    required String riwayahId,
    required Map<int, String> surahNamesMap,
  }) {
    final cacheKey = '${riwayahId}_$pageNumber';
    final cachedItems = _horizontalCanvasCache[cacheKey];
    if (cachedItems != null && cachedItems.isNotEmpty) {
      QuranHorizontalBenchmark.instance.recordTraceSpan(
        name: 'widget_page_canvas_cache',
        page: pageNumber,
        source: 'foreground',
        durationUs: 0,
        measurement: 'event',
        outcome: 'hit',
        details: {'canvas_item_count': cachedItems.length},
      );
      return Future<List<QuranPageCanvasItem>>.value(cachedItems);
    }

    final running = _horizontalCanvasInFlight[cacheKey];
    if (running != null) {
      QuranHorizontalBenchmark.instance.recordTraceSpan(
        name: 'widget_page_canvas_in_flight',
        page: pageNumber,
        source: 'foreground',
        durationUs: 0,
        measurement: 'event',
        outcome: 'joined',
      );
      final benchmark = QuranHorizontalBenchmark.instance;
      if (!benchmark.isRecording) return running;
      return benchmark.traceOperation(
        name: 'widget_page_canvas_in_flight_wait',
        page: pageNumber,
        source: 'foreground',
        action: () async => await running,
      );
    }
    QuranHorizontalBenchmark.instance.recordTraceSpan(
      name: 'widget_page_canvas_cache',
      page: pageNumber,
      source: 'foreground',
      durationUs: 0,
      measurement: 'event',
      outcome: 'miss',
    );

    late final Future<List<QuranPageCanvasItem>> future;
    future = QuranHorizontalBenchmark.instance.traceOperation(
      name: 'mushaf_page_canvas_prepare',
      page: pageNumber,
      source: 'foreground',
      details: {'riwayah': riwayahId},
      action: () async {
      final trace = developer.TimelineTask()
        ..start(
          'quran.horizontal.page.prepare',
          arguments: {'page': pageNumber, 'riwayah': riwayahId},
        );
      final totalStopwatch = Stopwatch()..start();
      var databaseDurationUs = 0;
      var layoutDurationUs = 0;
      try {
        final databaseStopwatch = Stopwatch()..start();
        final pageAyahs = await QuranHorizontalBenchmark.instance.traceOperation(
          name: 'sqlite_page_ayah_lookup',
          page: pageNumber,
          source: 'foreground',
          action: () => QuranDbService.instance.getAyahsByPage(pageNumber),
        );
        databaseStopwatch.stop();
        databaseDurationUs = databaseStopwatch.elapsedMicroseconds;
        trace.instant(
          'quran.horizontal.database.complete',
          arguments: {
            'page': pageNumber,
            'duration_us': databaseStopwatch.elapsedMicroseconds,
            'ayah_count': pageAyahs.length,
          },
        );
        if (pageAyahs.isEmpty) {
          QuranHorizontalBenchmark.instance.recordTraceSpan(
            name: 'page_preparation_empty_ayahs',
            page: pageNumber,
            source: 'foreground',
            durationUs: 0,
            measurement: 'event',
            outcome: 'empty',
          );
          return <QuranPageCanvasItem>[];
        }

        final layoutStopwatch = Stopwatch()..start();
        final items = await QuranLayoutService.instance.getPageCanvasItems(
          pageNumber: pageNumber,
          pageAyahs: pageAyahs,
          riwayahId: riwayahId,
          surahNamesMap: surahNamesMap,
        );
        layoutStopwatch.stop();
        layoutDurationUs = layoutStopwatch.elapsedMicroseconds;
        trace.instant(
          'quran.horizontal.layout.complete',
          arguments: {
            'page': pageNumber,
            'duration_us': layoutStopwatch.elapsedMicroseconds,
            'canvas_item_count': items.length,
          },
        );
        QuranHorizontalBenchmark.instance.recordTraceSpan(
          name: 'page_canvas_result',
          page: pageNumber,
          source: 'foreground',
          durationUs: 0,
          measurement: 'event',
          outcome: items.isEmpty ? 'empty' : 'ready',
          details: {
            'ayah_count': pageAyahs.length,
            'canvas_item_count': items.length,
          },
        );

        // لا نعيد إدخال صفحة قديمة في الكاش إذا اكتمل تحميلها بعد تقليب عدة صفحات.
        if (items.isNotEmpty && mounted &&
            (_currentPageNumber - pageNumber).abs() <= 5) {
          _horizontalCanvasCache[cacheKey] = items;
        }
        return items;
      } catch (error, stackTrace) {
        QuranHorizontalBenchmark.instance.recordTraceSpan(
          name: 'page_preparation_error',
          page: pageNumber,
          source: 'foreground',
          durationUs: 0,
          measurement: 'event',
          outcome: 'caught_error',
          details: {'error_type': error.runtimeType.toString()},
        );
        debugPrint('Mushaf page preparation failed ($cacheKey): $error\n$stackTrace');
        return <QuranPageCanvasItem>[];
      } finally {
        totalStopwatch.stop();
        QuranHorizontalBenchmark.instance.recordPreparation(
          page: pageNumber,
          databaseUs: databaseDurationUs,
          layoutUs: layoutDurationUs,
          totalUs: totalStopwatch.elapsedMicroseconds,
        );
        trace.instant(
          'quran.horizontal.page.prepare.complete',
          arguments: {
            'page': pageNumber,
            'duration_us': totalStopwatch.elapsedMicroseconds,
          },
        );
        trace.finish();
        if (identical(_horizontalCanvasInFlight[cacheKey], future)) {
          _horizontalCanvasInFlight.remove(cacheKey);
        }
      }
      },
    );

    _horizontalCanvasInFlight[cacheKey] = future;
    return future;
  }

  /// إيجاد أول آية تقع في الصفحة المستهدفة داخل السورة وجدولتها كهدف للتمرير الرأسي.
  Future<void> _resolveFirstAyahOfPageAndSetTarget(int surahNumber, int targetPage) async {
    try {
      final ayats = await _getSurahAyahsFuture(surahNumber);
      final match = ayats.where((a) => a.pageNumber == targetPage).firstOrNull;
      final targetAyah = match ??
          ayats.where((a) => a.pageNumber >= targetPage).firstOrNull ??
          ayats.firstOrNull;

      if (targetAyah != null && mounted) {
        _pendingScrollTargetAyah = targetAyah.ayahNumber;
        _scrollToTargetAyahInVerticalMode(targetAyah.ayahNumber);
      }
    } catch (_) {}
  }

  /// تنفيذ التمرير الرأسي الدقيق نحو الآية المستهدفة فور وجودها في شجرة الودجت
  void _scrollToTargetAyahInVerticalMode(int targetAyah) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final keyStr = '${_currentSurahNumber}_$targetAyah';
      final targetContext = _ayahKeys[keyStr]?.currentContext;
      final scrollController = _surahScrollControllers[_currentSurahNumber];

      if (targetContext != null && scrollController != null && scrollController.hasClients) {
        Scrollable.ensureVisible(
          targetContext,
          alignment: 0.12,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
        _pendingScrollTargetAyah = null;
      } else {
        // إعادة المحاولة عند اكتمال أول إطار للرسم إن لم تنتهِ الودجت بعد
        WidgetsBinding.instance.endOfFrame.then((_) {
          if (!mounted || _pendingScrollTargetAyah == null) return;
          final retryContext = _ayahKeys[keyStr]?.currentContext;
          if (retryContext != null && retryContext.mounted &&
              scrollController != null && scrollController.hasClients) {
            Scrollable.ensureVisible(
              retryContext,
              alignment: 0.12,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
            );
            _pendingScrollTargetAyah = null;
          }
        });
      }
    });
  }

  void _sanitizeRangeFields() {
    final parsedFrom = int.tryParse(_rangeFromController.text.trim()) ?? 1;
    final parsedTo = int.tryParse(_rangeToController.text.trim()) ?? _currentSurahMeta.versesCount;

    _rangeFromAyah = parsedFrom.clamp(1, _currentSurahMeta.versesCount);
    _rangeToAyah = parsedTo.clamp(1, _currentSurahMeta.versesCount);

    _rangeFromController.text = _rangeFromAyah.toString();
    _rangeToController.text = _rangeToAyah.toString();
    if (mounted) setState(() {});
  }

  void _triggerPrefetchForSurroundings(int page) {
    final riwayahId = QuranDbService.instance.activeRiwayah.id;

    // نكتفي بنافذة قريبة لتجنب منافسة تجهيز الصفحات الظاهرة على واجهة المستخدم.
    QuranLayoutService.instance.prefetchAdjacentPages(
      currentPage: page,
      riwayahId: riwayahId,
      window: 2,
    );

    final Map<int, String> surahNamesMap = {
      for (final s in widget.dynamicIndex.surahs) s.number: s.nameAr
    };

    // تجهيز أقرب صفحتين فقط (سابقة ولاحقة) ومشاركة نفس Future مع PageView.
    for (final offset in [-1, 1]) {
      final pNum = page + offset;
      if (pNum >= 1 && pNum <= widget.dynamicIndex.totalPages) {
        unawaited(
          _getHorizontalCanvasItems(
            pageNumber: pNum,
            riwayahId: riwayahId,
            surahNamesMap: surahNamesMap,
          ),
        );
      }
    }

    // حافظ على نطاق صغير للكاش. استخدم آخر فاصل لأن معرف الرواية قد يحتوي على _.
    _horizontalCanvasCache.removeWhere((key, _) {
      final separator = key.lastIndexOf('_');
      if (separator < 0) return false;
      final cachedPage = int.tryParse(key.substring(separator + 1));
      return cachedPage != null &&
          (cachedPage < page - 5 || cachedPage > page + 5);
    });
  }

  QuranReadingPosition _readingPositionSnapshot() {
    String? displayMode;
    try {
      displayMode = context.read<SettingsProvider>().isHorizontalMushaf
          ? 'horizontal'
          : 'vertical';
    } catch (_) {
      displayMode = null;
    }
    return QuranReadingPosition(
      riwayahId: QuranDbService.instance.activeRiwayah.id,
      surahNumber: _currentSurahNumber,
      ayahNumber: _currentAyahNumber,
      pageNumber: _currentPageNumber,
      juzNumber: _currentJuzNumber,
      displayMode: displayMode,
      updatedAt: DateTime.now().microsecondsSinceEpoch,
    );
  }

  void _saveReadingSession() {
    _readingPositionSaveDebounce?.cancel();
    _positionLookupGeneration++;
    final snapshot = _readingPositionSnapshot();
    _readingPositionSaveDebounce = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(
        QuranReadingStateRepository.saveReadingPosition(snapshot).catchError(
          (Object error, StackTrace stackTrace) {
            debugPrint('Unable to persist Quran reading position: $error');
          },
        ),
      ),
    );
  }

  Future<void> _flushReadingSessionSave() async {
    _readingPositionSaveDebounce?.cancel();
    _readingPositionSaveDebounce = null;
    await QuranReadingStateRepository.saveReadingPosition(
      _readingPositionSnapshot(),
    );
  }

  Future<void> _clearReadingSessionOnExit() async {
    _isExplicitExit = true;
    try {
      await _flushReadingSessionSave();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_active_screen');
    } catch (error) {
      debugPrint('Unable to close Quran reading session: $error');
    }
  }

  Future<void> _resolveInitialReadingPosition() async {
    final generation = ++_positionLookupGeneration;
    try {
      final ayahs = await _getSurahAyahsFuture(_currentSurahNumber);
      if (!mounted || generation != _positionLookupGeneration || ayahs.isEmpty) return;

      AyahItem? target;
      final initialAyah = widget.initialAyahNumber;
      if (initialAyah != null) {
        target = ayahs.where((ayah) => ayah.ayahNumber == initialAyah).firstOrNull;
      }
      if (target == null && widget.initialPage != null) {
        target = ayahs.where((ayah) => ayah.pageNumber == widget.initialPage).firstOrNull ??
            ayahs.where((ayah) => ayah.pageNumber > widget.initialPage!).firstOrNull;
      }
      target ??= ayahs.first;

      _applyReadingAyah(target, persist: true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_horizontalPageController.hasClients &&
            _horizontalPageController.page?.round() != target!.pageNumber - 1) {
          _horizontalPageController.jumpToPage(target.pageNumber - 1);
        }
      });
    } catch (error) {
      debugPrint('Unable to resolve initial Quran reading position: $error');
    }
  }

  void _applyReadingAyah(AyahItem ayah, {bool persist = true}) {
    if (!mounted) return;
    setState(() {
      _currentSurahNumber = ayah.surahNumber;
      _currentSurahMeta = widget.dynamicIndex.surahs.firstWhere(
        (surah) => surah.number == ayah.surahNumber,
        orElse: () => _currentSurahMeta,
      );
      _currentAyahNumber = ayah.ayahNumber;
      _currentPageNumber = ayah.pageNumber;
      _currentJuzNumber = ayah.juzNumber;
    });
    _readingPositionRevision.value++;
    if (persist) _saveReadingSession();
  }

  Future<void> _updateReadingPositionFromPage(
    int pageNumber, {
    int? preferredSurah,
  }) async {
    final generation = ++_positionLookupGeneration;
    try {
      final ayahs = await QuranDbService.instance.getAyahsByPage(pageNumber);
      if (!mounted || generation != _positionLookupGeneration || ayahs.isEmpty) return;
      final target = (preferredSurah == null
              ? null
              : ayahs.where((ayah) => ayah.surahNumber == preferredSurah).firstOrNull) ??
          ayahs.first;
      _applyReadingAyah(target);
    } catch (error) {
      debugPrint('Unable to resolve Quran page position $pageNumber: $error');
    }
  }

  AyahItem? _findFirstVisibleAyah(
    int surahNumber,
    List<AyahItem> ayahs,
  ) {
    final viewportTop = MediaQuery.paddingOf(context).top + 42.0;
    final viewportBottom = MediaQuery.sizeOf(context).height;
    AyahItem? firstBelowTop;
    double? firstBelowTopY;
    AyahItem? lastAboveTop;
    double? lastAboveTopY;

    for (final ayah in ayahs) {
      final key = _ayahKeys['${surahNumber}_${ayah.ayahNumber}'];
      final renderObject = key?.currentContext?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) continue;
      final y = renderObject.localToGlobal(Offset.zero).dy;
      if (y >= viewportTop && y <= viewportBottom) {
        if (firstBelowTopY == null || y < firstBelowTopY) {
          firstBelowTop = ayah;
          firstBelowTopY = y;
        }
      } else if (y < viewportTop &&
          (lastAboveTopY == null || y > lastAboveTopY)) {
        lastAboveTop = ayah;
        lastAboveTopY = y;
      }
    }
    return firstBelowTop ?? lastAboveTop;
  }

  Future<void> _loadSavedBookmarks() async {
    try {
      final active=QuranDbService.instance.activeRiwayah.id;
      final markers=await QuranReadingStateRepository.loadReadingMarkers();
      final visible=<String>{};
      for(final marker in markers) {
        if(marker.originRiwayahId==active){visible.add('${marker.surahNumber}_${marker.originAyahNumber}');continue;}
        var refs=marker.hafsAyahs;
        if(refs.isEmpty) {
          final forward=await AyahMappingService.instance.resolveHafsAyahs(riwayahId:marker.originRiwayahId,surahNumber:marker.surahNumber,ayahNumber:marker.originAyahNumber);
          if(forward.isResolved) {
            refs=forward.hafsAyahs;
            await QuranReadingStateRepository.saveReadingMarker(QuranReadingMarker(markerId:marker.markerId,surahNumber:marker.surahNumber,originRiwayahId:marker.originRiwayahId,originAyahNumber:marker.originAyahNumber,hafsAyahs:refs,mappingToken:forward.cacheToken));
          }
        }
        for(final ref in refs) {
          final reverse=await AyahMappingService.instance.resolveSourceAyahsFromHafs(riwayahId:active,surahNumber:marker.surahNumber,hafsAyahNumber:ref);
          if(reverse.isResolved) visible.addAll(reverse.ayahs.map((a)=>'${marker.surahNumber}_$a'));
        }
      }
      if(mounted)setState(()=>_activeBookmarks..clear()..addAll(visible));
    } catch(e){debugPrint('Unable to restore Quran reading bookmarks: $e');}
  }

  Future<void> _toggleReadingBookmark(int surahNumber,int ayahNumber) async {
    HapticFeedback.lightImpact();
    final prefix='${surahNumber}_';
    if(_activeBookmarks.any((key)=>key.startsWith(prefix))) {
      setState(()=>_activeBookmarks.removeWhere((key)=>key.startsWith(prefix)));
      await QuranReadingStateRepository.removeReadingMarker(surahNumber);
      return;
    }
    final riwayah=QuranDbService.instance.activeRiwayah.id;
    final forward=await AyahMappingService.instance.resolveHafsAyahs(riwayahId:riwayah,surahNumber:surahNumber,ayahNumber:ayahNumber);
    final marker=QuranReadingMarker(markerId:'surah-$surahNumber',surahNumber:surahNumber,originRiwayahId:riwayah,originAyahNumber:ayahNumber,hafsAyahs:forward.isResolved?forward.hafsAyahs:const [],mappingToken:forward.cacheToken);
    await QuranReadingStateRepository.saveReadingMarker(marker);
    if(mounted)setState(()=>_activeBookmarks..removeWhere((key)=>key.startsWith(prefix))..add('${surahNumber}_$ayahNumber'));
  }

  void _onActiveAyahChanged() {
    final activeAyah = QuranAudioService.instance.activeAyahNotifier.value;
    final activeSurah = QuranAudioService.instance.activeSurahNotifier.value;

    if (activeSurah != null && activeAyah != null && mounted) {
      final settings = context.read<SettingsProvider>();

      if (settings.isHorizontalMushaf) {
        QuranDbService.instance.getAyahsBySurah(activeSurah).then((ayat) {
          final targetAyahItem = ayat.where((a) => a.ayahNumber == activeAyah).firstOrNull;
          if (targetAyahItem != null && targetAyahItem.pageNumber != _currentPageNumber) {
            final targetPage = targetAyahItem.pageNumber;
            if (_horizontalPageController.hasClients) {
              _horizontalPageController.animateToPage(
                targetPage - 1,
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
              );
            }
          }
        });
      } else if (activeSurah == _currentSurahNumber) {
        final isRecentlyManual = _lastManuallyTappedAyah == activeAyah &&
            _lastManuallyTappedTime != null &&
            DateTime.now().difference(_lastManuallyTappedTime!).inMilliseconds < 2500;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          final keyStr = '${activeSurah}_$activeAyah';
          final keyContext = _ayahKeys[keyStr]?.currentContext;
          final scrollController = _surahScrollControllers[_currentSurahNumber];

          if (keyContext != null && scrollController != null && scrollController.hasClients) {
            final box = keyContext.findRenderObject() as RenderBox?;
            if (box != null && box.hasSize) {
              final position = box.localToGlobal(Offset.zero);
              final mediaQuery = MediaQuery.of(context);
              final topBarHeight = 38.0 + mediaQuery.padding.top;
              final screenHeight = mediaQuery.size.height;

              final visibleTop = topBarHeight + 10;
              final visibleBottom = screenHeight - mediaQuery.padding.bottom - 75;

              final itemTop = position.dy;
              final itemBottom = position.dy + box.size.height;

              final isOutside = (itemTop < visibleTop) || (itemBottom > visibleBottom);

              if (isOutside && !isRecentlyManual) {
                Scrollable.ensureVisible(
                  keyContext,
                  alignment: 0.20,
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                );
              }
            }
          }
        });
      }
    }
  }

  void _disposeRecognizers() {
    for (final r in _textRecognizers.values) {
      r.dispose();
    }
    _textRecognizers.clear();
    for (final r in _markerRecognizers.values) {
      r.dispose();
    }
    _markerRecognizers.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_flushReadingSessionSave().catchError((error) {
        debugPrint('Unable to flush Quran position on app lifecycle change: $error');
      }));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _longPressTimer?.cancel();
    _singleTapTimer?.cancel();
    _readingPositionSaveDebounce?.cancel();
    if (!_isExplicitExit) {
      unawaited(_flushReadingSessionSave().catchError((error) {
        debugPrint('Unable to flush Quran position on dispose: $error');
      }));
    }
    QuranAudioService.instance.activeAyahNotifier.removeListener(_onActiveAyahChanged);
    _disposeRecognizers();
    _horizontalPageController.dispose();
    _verticalSurahsPageController.dispose();
    _rangeFromController.dispose();
    _rangeToController.dispose();
    _rangeFromFocusNode.dispose();
    _rangeToFocusNode.dispose();
    _readingPositionRevision.dispose();
    for (final c in _surahScrollControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _handleMarginTap() {
    final bool isCurrentlyVisible = QuranAudioService.instance.isPlaying ||
        QuranAudioService.instance.currentAyah != null ||
        _isRangeActive ||
        _isCapsuleManuallyShown;

    if (isCurrentlyVisible) {
      QuranAudioService.instance.stop();
      setState(() {
        _isCapsuleManuallyShown = false;
        _isRangeActive = false;
        _isSpeedScrubberActive = false;
      });
    } else {
      setState(() {
        _isCapsuleManuallyShown = true;
      });
    }
  }

  Future<void> _reciteAyahNumber(int surahNumber, int ayahNumber) async {
    _lastManuallyTappedAyah = ayahNumber;
    _lastManuallyTappedTime = DateTime.now();

    QuranAudioService.instance.activeSurahNotifier.value = surahNumber;
    QuranAudioService.instance.activeAyahNotifier.value = ayahNumber;

    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    await QuranAudioService.instance.playAyah(
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      riwayahId: riwayahId,
    );
  }

  Future<AyahItem> _getAyahItem(int surahNumber, int ayahNumber) async {
    final list = await QuranDbService.instance.getAyahsBySurah(surahNumber);
    return list.where((a) => a.ayahNumber == ayahNumber).firstOrNull ??
        AyahItem(
          surahNumber: surahNumber,
          ayahNumber: ayahNumber,
          pageNumber: 1,
          text: '',
        );
  }

  void _shareAyahItem(AyahItem ayah) {
    final cleanText = ayah.text.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '').trim();
    final surahName = widget.dynamicIndex.surahs
            .where((s) => s.number == ayah.surahNumber)
            .firstOrNull
            ?.nameAr ??
        _currentSurahMeta.nameAr;
    final shareText = '$cleanText\n[سورة $surahName - الآية ${ayah.ayahNumber}]\nتطبيق ملتزم 🕋';
    Share.share(shareText);
  }

  void _openAyahAttachmentsSheet(AyahItem ayah, AppPalette palette, bool isAr, String fontFamily) {
    final surahMeta = widget.dynamicIndex.surahs
            .where((s) => s.number == ayah.surahNumber)
            .firstOrNull ??
        _currentSurahMeta;
    AyahAttachmentsDialog.show(
      context,
      ayah: ayah,
      surahMeta: surahMeta,
      palette: palette,
      isAr: isAr,
      fontFamily: fontFamily,
      riwayahId: QuranDbService.instance.activeRiwayah.id,
    );
  }

  void _onAyahTouchDown(int surahNumber, int ayahNumber) {
    _longPressTriggered = false;
    _longPressTimer?.cancel();

    _longPressTimer = Timer(const Duration(milliseconds: 380), () async {
      _longPressTriggered = true;
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      _lastTappedSurahNumber = null;
      _lastTappedAyahNumber = null;
      HapticFeedback.mediumImpact();
      final item = await _getAyahItem(surahNumber, ayahNumber);
      _shareAyahItem(item);
    });
  }

  void _onAyahTouchCancel() {
    _longPressTimer?.cancel();
    _longPressTriggered = false;
  }

  void _onAyahTouchUp(
    int surahNumber,
    int ayahNumber,
    AppPalette palette,
    bool isAr,
    String fontFamily,
  ) {
    _longPressTimer?.cancel();

    if (_longPressTriggered) {
      _longPressTriggered = false;
      return;
    }

    final now = DateTime.now();
    final isDoubleTap = (_lastTappedSurahNumber == surahNumber &&
            _lastTappedAyahNumber == ayahNumber) &&
        (now.difference(_lastTapTime).inMilliseconds < 270);

    if (isDoubleTap) {
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      _lastTappedSurahNumber = null;
      _lastTappedAyahNumber = null;
      HapticFeedback.mediumImpact();
      _getAyahItem(surahNumber, ayahNumber).then((item) {
        _openAyahAttachmentsSheet(item, palette, isAr, fontFamily);
      });
    } else {
      _lastTappedSurahNumber = surahNumber;
      _lastTappedAyahNumber = ayahNumber;
      _lastTapTime = now;
      _singleTapTimer?.cancel();

      _singleTapTimer = Timer(const Duration(milliseconds: 270), () {
        if (_lastTappedSurahNumber == surahNumber && _lastTappedAyahNumber == ayahNumber) {
          _lastTappedSurahNumber = null;
          _lastTappedAyahNumber = null;
          HapticFeedback.selectionClick();
          _reciteAyahNumber(surahNumber, ayahNumber);
        }
      });
    }
  }

  Future<void> _playEntireSurah() async {
    HapticFeedback.lightImpact();
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    await QuranAudioService.instance.playFullSurah(
      surahNumber: _currentSurahNumber,
      totalVerses: _currentSurahMeta.versesCount,
      riwayahId: riwayahId,
    );
  }

  Future<void> _playEntireJuz() async {
    HapticFeedback.lightImpact();
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    final juzNumber = _currentJuzNumber;
    if (juzNumber == null) return;
    final juzAyat = await QuranDbService.instance.getAyahsByJuz(juzNumber);
    if (juzAyat.isEmpty) return;

    final queue = juzAyat.map((a) => AyahQueueTarget(
      surahNumber: a.surahNumber,
      ayahNumber: a.ayahNumber,
    )).toList();

    await QuranAudioService.instance.playAyahQueue(
      queue: queue,
      riwayahId: riwayahId,
    );
  }

  Future<void> _playEntirePage() async {
    HapticFeedback.lightImpact();
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    final pageAyat = await QuranDbService.instance.getAyahsByPage(_currentPageNumber);
    if (pageAyat.isEmpty) return;

    final queue = pageAyat.map((a) => AyahQueueTarget(
      surahNumber: a.surahNumber,
      ayahNumber: a.ayahNumber,
    )).toList();

    await QuranAudioService.instance.playAyahQueue(
      queue: queue,
      riwayahId: riwayahId,
    );
  }

  void _openInlineRangeMode() {
    HapticFeedback.selectionClick();
    _rangeFromAyah = QuranAudioService.instance.rangeFromAyah ?? 1;
    _rangeToAyah = QuranAudioService.instance.rangeToAyah ?? _currentSurahMeta.versesCount;
    _rangeVerseRepeat = QuranAudioService.instance.verseRepeatCount;
    _rangeRangeRepeat = QuranAudioService.instance.rangeRepeatCount;
    _rangeFromController.text = _rangeFromAyah.toString();
    _rangeToController.text = _rangeToAyah.toString();

    setState(() {
      _isSpeedScrubberActive = false;
      _isRangeActive = true;
    });
  }

  Future<void> _confirmAndPlayRange() async {
    HapticFeedback.selectionClick();
    _sanitizeRangeFields();

    final minAyah = math.min(_rangeFromAyah, _rangeToAyah);
    final maxAyah = math.max(_rangeFromAyah, _rangeToAyah);

    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    await QuranAudioService.instance.playRange(
      surahNumber: _currentSurahNumber,
      fromAyah: minAyah,
      toAyah: maxAyah,
      riwayahId: riwayahId,
      verseRepeatCount: _rangeVerseRepeat,
      rangeRepeatCount: _rangeRangeRepeat,
    );

    if (mounted) {
      setState(() {
        _isRangeActive = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final paletteId = settings.currentPaletteId;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final activeRiwayah = QuranDbService.instance.activeRiwayah;
    final activeFontFamily = activeRiwayah.fontFamily;
    final isHorizontal = settings.isHorizontalMushaf;
    final platformTextScaler = AppTextScalerScope.platformOf(context);

    // المزامنة اللحظية الفورية عند التبديل بين الوضعين الأفقي والعامودي
    if (_lastKnownIsHorizontal != null && _lastKnownIsHorizontal != isHorizontal) {
      if (!isHorizontal) {
        // تم التحويل إلى الوضع العامودي: قفز مباشر لسورة القراءة الحالية وجدولة التمرير
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_verticalSurahsPageController.hasClients) {
            _verticalSurahsPageController.jumpToPage(_currentSurahNumber - 1);
          }
          _resolveFirstAyahOfPageAndSetTarget(_currentSurahNumber, _currentPageNumber);
        });
      } else {
        // Give the visible page priority, then continue the remaining pack in background.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_horizontalPageController.hasClients) {
            _horizontalPageController.jumpToPage((_currentPageNumber - 1).clamp(0, widget.dynamicIndex.totalPages - 1));
          }
          QuranLayoutService.instance.prioritizePageForHorizontal(
            riwayahId: activeRiwayah.id,
            pageNumber: _currentPageNumber,
          );
        });
      }
    }
    _lastKnownIsHorizontal = isHorizontal;

    const TextStyle headerStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: AppColors.textSecondary,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 10.0),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.borderLight, width: 0.6)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      isAr ? Icons.arrow_back : Icons.arrow_forward,
                      size: 19,
                      color: AppColors.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    splashRadius: 18,
                    tooltip: isAr ? 'خروج' : 'Back',
                    onPressed: () async {
                      await _clearReadingSessionOnExit();
                      QuranAudioService.instance.stop();
                      if (context.mounted) Navigator.pop(context);
                    },
                  ),
                  const SizedBox(width: 8),
                  _buildHeaderDivider(),
                  const SizedBox(width: 8),

                  InkWell(
                    onTap: _currentJuzNumber == null ? null : _playEntireJuz,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _readingPositionRevision,
                        builder: (context, _, __) {
                          final juzNumber = _currentJuzNumber;
                          final juzLabel = juzNumber == null
                              ? '—'
                              : NumberFormatterService.format(
                                  juzNumber.toString(),
                                  isArabicDigits: isArabicDigits,
                                );
                          return Text(
                            '${isAr ? "الجزء" : "Juz"} $juzLabel',
                            style: headerStyle,
                          );
                        },
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),
                  _buildHeaderDivider(),
                  const SizedBox(width: 8),

                  InkWell(
                    onTap: _playEntirePage,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _readingPositionRevision,
                        builder: (context, _, __) => Text(
                          NumberFormatterService.format(
                            _currentPageNumber.toString(),
                            isArabicDigits: isArabicDigits,
                          ),
                          style: headerStyle,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),
                  _buildHeaderDivider(),
                  const SizedBox(width: 8),

                  InkWell(
                    onTap: _playEntireSurah,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _readingPositionRevision,
                        builder: (context, _, __) => Text(
                          _currentSurahMeta.nameAr,
                          style: headerStyle,
                        ),
                      ),
                    ),
                  ),

                  const Spacer(),
                  if (quranHorizontalBenchmarkEnabled && isHorizontal)
                    IconButton(
                      icon: const Icon(
                        Icons.speed_rounded,
                        size: 19,
                        color: AppColors.textSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: isAr ? 'قياس الأداء' : 'Performance benchmark',
                      onPressed: () {
                        showModalBottomSheet<void>(
                          context: context,
                          useSafeArea: true,
                          isScrollControlled: true,
                          backgroundColor: Colors.transparent,
                          builder: (_) => const QuranHorizontalBenchmarkOverlay(),
                        );
                      },
                    ),
                  if (isHorizontal) ...[
                    _buildLayoutDownloadControl(
                      riwayahId: activeRiwayah.id,
                      pageNumber: _currentPageNumber,
                      palette: palette,
                      isAr: isAr,
                    ),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    icon: const Icon(
                      Icons.tune_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: isAr ? 'الإعدادات' : 'Settings',
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MushafSettingsScreen(
                            currentSurahNumber: _currentSurahNumber,
                            currentSurahName: _currentSurahMeta.nameAr,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        textScaler: platformTextScaler,
                      ),
                      child: isHorizontal
                          ? _buildHorizontalMushafPageView(
                              paletteId: paletteId,
                              palette: palette,
                              isAr: isAr,
                              fontFamily: activeFontFamily,
                              riwayahId: activeRiwayah.id,
                              isBold: settings.isQuranBold,
                            )
                          : _buildHorizontalSurahsPageViewForVerticalMode(
                              paletteId: paletteId,
                              palette: palette,
                              activeFontFamily: activeFontFamily,
                              quranFontSize: settings.quranFontSize,
                              isAr: isAr,
                              isBold: settings.isQuranBold,
                            ),
                    ),
                  ),

                  Positioned(
                    left: 18,
                    right: 18,
                    bottom: 12,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: QuranAudioService.instance.isPlayingNotifier,
                      builder: (context, isPlaying, _) {
                        return ValueListenableBuilder<int?>(
                          valueListenable: QuranAudioService.instance.activeAyahNotifier,
                          builder: (context, activeAyah, _) {
                            final bool showAudioBar = isPlaying ||
                                activeAyah != null ||
                                _isRangeActive ||
                                _isCapsuleManuallyShown;

                            return AnimatedSlide(
                              offset: showAudioBar ? Offset.zero : const Offset(0, 1.4),
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutCubic,
                              child: AnimatedOpacity(
                                opacity: showAudioBar ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 220),
                                child: IgnorePointer(
                                  ignoring: !showAudioBar,
                                  child: _buildFloatingAudioCapsule(
                                    context,
                                    palette,
                                    isAr,
                                    isArabicDigits,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLayoutDownloadControl({
    required String riwayahId,
    required int pageNumber,
    required AppPalette palette,
    required bool isAr,
  }) {
    return ValueListenableBuilder<QuranLayoutDownloadProgress>(
      valueListenable: QuranLayoutService.instance.progressFor(riwayahId),
      builder: (context, progress, _) {
        final downloading =
            progress.status == QuranLayoutDownloadStatus.downloading;
        final paused = progress.status == QuranLayoutDownloadStatus.paused;
        final failed = progress.status == QuranLayoutDownloadStatus.failed;
        final complete = progress.status == QuranLayoutDownloadStatus.complete;
        final icon = downloading
            ? Icons.close_rounded
            : complete
                ? Icons.check_rounded
                : paused || failed
                    ? Icons.play_arrow_rounded
                    : Icons.cloud_download_outlined;
        final tooltip = downloading
            ? (isAr ? 'إيقاف تنزيل التخطيطات مؤقتاً' : 'Pause layout download')
            : paused
                ? (isAr ? 'استئناف تنزيل التخطيطات' : 'Resume layout download')
                : failed
                    ? (isAr ? 'إعادة المحاولة' : 'Retry layouts')
                    : complete
                        ? (isAr ? 'اكتمل تنزيل التخطيطات' : 'Layouts downloaded')
                        : (isAr ? 'تنزيل تخطيطات الصفحات' : 'Download page layouts');

        return SizedBox(
          width: 38,
          height: 38,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!complete)
                SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    value: progress.status == QuranLayoutDownloadStatus.idle
                        ? 0
                        : progress.fraction,
                    strokeWidth: 2.4,
                    color: palette.primary,
                    backgroundColor: AppColors.borderLight,
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                tooltip: tooltip,
                icon: Icon(icon, size: 18, color: palette.primary),
                onPressed: downloading
                    ? () => QuranLayoutService.instance
                        .pauseRiwayahLayoutsDownload(riwayahId)
                    : complete
                        ? null
                        : () => unawaited(
                              QuranLayoutService.instance
                                  .resumeRiwayahLayoutsDownload(
                                riwayahId,
                                priorityPage: pageNumber,
                              )
                                  .catchError((error) {
                                debugPrint('Layout retry failed: $error');
                                return const QuranLayoutDownloadResult(
                                  processedPages: 0,
                                  availablePages: 0,
                                  failedPages: [],
                                  cancelled: false,
                                );
                              }),
                            ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeaderDivider() {
    return Container(
      width: 1.2,
      height: 12,
      color: AppColors.borderLight,
    );
  }

  Widget _buildHorizontalMushafPageView({
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required String riwayahId,
    required bool isBold,
  }) {
    final Map<int, String> surahNamesMap = {
      for (final s in widget.dynamicIndex.surahs) s.number: s.nameAr
    };

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        final metrics = notification.metrics;
        if (metrics is! PageMetrics || metrics.page == null) return false;
        final pagePosition = metrics.page!;

        if (notification is ScrollStartNotification &&
            notification.dragDetails != null) {
          // A new drag may interrupt a partially completed ballistic scroll.
          // Re-anchor to the page currently nearest the viewport centre.
          _horizontalSnapAnchorIndex = pagePosition.round();
          QuranHorizontalBenchmark.instance.recordSwipeStart(
            pagePosition: pagePosition,
          );
        } else if (notification is ScrollUpdateNotification &&
            notification.dragDetails != null) {
          QuranHorizontalBenchmark.instance.recordSwipeUpdate(
            pagePosition: pagePosition,
          );
        } else if (notification is ScrollEndNotification) {
          // Commit the new anchor only after the page has actually settled.
          _horizontalSnapAnchorIndex = pagePosition.round();
          QuranHorizontalBenchmark.instance.recordSwipeEnd(
            pagePosition: pagePosition,
          );
        }
        return false;
      },
      child: PageView.builder(
        key: const ValueKey<String>('quran.horizontal.page_view'),
        controller: _horizontalPageController,
        // Let SnappyMushafScrollPhysics choose the snap threshold. When this is
        // true, PageView wraps the supplied physics in PageScrollPhysics and
        // overrides the custom 10% drag threshold with its midpoint rule.
        pageSnapping: false,
        physics: SnappyMushafScrollPhysics(
          anchorIndexProvider: () => _horizontalSnapAnchorIndex,
        ),
      itemCount: widget.dynamicIndex.totalPages,
      onPageChanged: (pageIndex) {
        final pageNum = pageIndex + 1;
        QuranHorizontalBenchmark.instance.recordPageChange(pageNum);
        developer.Timeline.instantSync(
          'quran.horizontal.page_changed',
          arguments: {'page': pageNum},
        );
        final surahFound = widget.dynamicIndex.getSurahForPage(pageNum);

        setState(() {
          _currentPageNumber = pageNum;
          _currentJuzNumber = null;
          if (surahFound != null) {
            _currentSurahNumber = surahFound.number;
            _currentSurahMeta = surahFound;
          }
        });
        _readingPositionRevision.value++;

        // A page may cross a juz boundary; use its first actual ayah as the
        // displayed reading position instead of estimating from page number.
        unawaited(_updateReadingPositionFromPage(
          pageNum,
          preferredSurah: surahFound?.number,
        ));

        if (_verticalSurahsPageController.hasClients) {
          _verticalSurahsPageController.jumpToPage(_currentSurahNumber - 1);
        }
        _triggerPrefetchForSurroundings(pageNum);
      },
      itemBuilder: (context, pageIndex) {
        final pageNum = pageIndex + 1;
        final cacheKey = '${riwayahId}_$pageNum';

        final inMemoryItems = _horizontalCanvasCache[cacheKey];
        if (inMemoryItems != null && inMemoryItems.isNotEmpty) {
          return RepaintBoundary(
            key: ValueKey<String>('quran.horizontal.page.$pageNum'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6.0),
              child: _buildCanvasPageContent(
                items: inMemoryItems,
                pageNum: pageNum,
                paletteId: paletteId,
                palette: palette,
                isAr: isAr,
                fontFamily: fontFamily,
                isBold: isBold,
                surahNamesMap: surahNamesMap,
              ),
            ),
          );
        }

        return RepaintBoundary(
          key: ValueKey<String>('quran.horizontal.page.$pageNum'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0),
            child: FutureBuilder<List<QuranPageCanvasItem>>(
              future: _getHorizontalCanvasItems(
                pageNumber: pageNum,
                riwayahId: riwayahId,
                surahNamesMap: surahNamesMap,
              ),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !_horizontalCanvasCache.containsKey(cacheKey)) {
                  return Center(
                    child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
                  );
                }

                final items = snapshot.data ?? [];

                if (items.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isAr
                                ? 'تخطيط المصحف الأفقي غير متوفر حالياً لهذه الرواية'
                                : 'Horizontal layout is currently not available for this Riwayah',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                              height: 1.6,
                            ),
                          ),
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              await QuranLayoutService.instance.prioritizePageForHorizontal(
                                riwayahId: riwayahId,
                                pageNumber: pageNum,
                              );
                              if (!mounted) return;
                              setState(() {
                                _horizontalCanvasCache.remove(cacheKey);
                                _horizontalCanvasInFlight.remove(cacheKey);
                              });
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                              child: Text(
                                isAr ? 'إعادة محاولة تخطيط هذه الصفحة' : 'Retry this page layout',
                                style: TextStyle(
                                  fontSize: 13.0,
                                  fontWeight: FontWeight.w600,
                                  color: palette.primary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              context.read<SettingsProvider>().setMushafDisplayMode('vertical');
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                              child: Text(
                                isAr ? 'الانتقال إلى العرض العامودي' : 'Switch to Vertical Mode',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: palette.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return _buildCanvasPageContent(
                  items: items,
                  pageNum: pageNum,
                  paletteId: paletteId,
                  palette: palette,
                  isAr: isAr,
                  fontFamily: fontFamily,
                  isBold: isBold,
                  surahNamesMap: surahNamesMap,
                );
              },
            ),
          ),
        );
      },
      ),
    );
  }

  double _horizontalTokenWidth({
    required QuranDisplayToken token,
    required int pageNumber,
    required String fontFamily,
    required TextScaler textScaler,
    required TextStyle defaultTextStyle,
    double? baseFontSize,
    FontWeight? wordWeight,
  }) {
    final isMarker = token.isAyahMarker;
    final effectiveBaseFontSize = baseFontSize ?? _kHorizontalQuranFontSize;
    final text = isMarker
        ? NumberFormatterService.format(token.text, isArabicDigits: true)
        : token.text;
    final fontSize = isMarker
        ? effectiveBaseFontSize * _kHorizontalAyahMarkerScale
        : effectiveBaseFontSize;
    // Page sizing defaults to bold for safety; line spacing can request the
    // exact current weight so normal-weight pages retain the same justification.
    final weight = isMarker
        ? (defaultTextStyle.fontWeight ?? FontWeight.normal)
        : (wordWeight ?? FontWeight.bold);
    final cacheKey = <Object>[
      fontFamily,
      text,
      fontSize,
      textScaler.scale(fontSize),
      weight.value,
      defaultTextStyle.hashCode,
      isMarker,
    ].join('\\u0000');

    if (!_horizontalTokenWidthCache.containsKey(cacheKey) &&
        _horizontalTokenWidthCache.length >= 4096) {
      _horizontalTokenWidthCache.remove(_horizontalTokenWidthCache.keys.first);
    }

    final cachedWidth = _horizontalTokenWidthCache[cacheKey];
    if (cachedWidth != null) {
      QuranHorizontalBenchmark.instance.recordTextMeasurement(
        page: pageNumber,
        cacheHit: true,
        durationUs: 0,
        textLength: text.length,
        isMarker: isMarker,
      );
      return cachedWidth;
    }

    final benchmark = QuranHorizontalBenchmark.instance;
    final measureStopwatch = benchmark.isRecording ? (Stopwatch()..start()) : null;
    final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: defaultTextStyle.merge(
            TextStyle(
              fontFamily: fontFamily,
              fontSize: fontSize,
              fontWeight: weight,
              height: 1.0,
            ),
          ),
        ),
        textDirection: TextDirection.rtl,
        textScaler: textScaler,
      )..layout();
    final width = painter.width + (isMarker ? 3.0 : 1.0);
    painter.dispose();
    measureStopwatch?.stop();
    _horizontalTokenWidthCache[cacheKey] = width;
    benchmark.recordTextMeasurement(
      page: pageNumber,
      cacheHit: false,
      durationUs: measureStopwatch?.elapsedMicroseconds ?? 0,
      textLength: text.length,
      isMarker: isMarker,
    );
    return width;
  }

  double _calculateHorizontalPageFontSize({
    required List<QuranPageCanvasItem> items,
    required int pageNumber,
    required String fontFamily,
    required TextScaler textScaler,
  }) {
    final defaultTextStyle = DefaultTextStyle.of(context).style;
    var pageFontSize = _kHorizontalQuranFontSize;

    for (final item in items) {
      if (!item.isLine || item.lineLayout == null) continue;

      var lineWidth = 0.0;
      for (final token in item.lineLayout!.tokens) {
        lineWidth += _horizontalTokenWidth(
          token: token,
          pageNumber: pageNumber,
          fontFamily: fontFamily,
          textScaler: textScaler,
          defaultTextStyle: defaultTextStyle,
        );
      }
      if (lineWidth <= _kHorizontalSafeLineWidth || lineWidth <= 0) continue;

      final requiredFontSize =
          _kHorizontalQuranFontSize * _kHorizontalSafeLineWidth / lineWidth;
      pageFontSize = math.min(pageFontSize, requiredFontSize).toDouble();
    }

    if (pageFontSize >= _kHorizontalQuranFontSize) {
      return _kHorizontalQuranFontSize;
    }

    // Round down to the nearest hundredth to retain a small edge-safety margin.
    return (pageFontSize * 100).floorToDouble() / 100.0;
  }

  int _countLineWords(QuranLineLayout line) =>
      line.tokens.where((token) => token.isWord).length;

  Widget _buildCanvasPageContent({
    required List<QuranPageCanvasItem> items,
    required int pageNum,
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required bool isBold,
    required Map<int, String> surahNamesMap,
  }) {
    return ValueListenableBuilder<int?>(
      valueListenable: QuranAudioService.instance.activeSurahNotifier,
      builder: (context, activeSurah, _) {
        return ValueListenableBuilder<int?>(
          valueListenable: QuranAudioService.instance.activeAyahNotifier,
          builder: (context, activeAyah, _) {
            final benchmark = QuranHorizontalBenchmark.instance;
            final fontMeasureStopwatch =
                benchmark.isRecording ? (Stopwatch()..start()) : null;
            final pageFontSize = developer.Timeline.timeSync(
              'quran.horizontal.font_measure',
              () => _calculateHorizontalPageFontSize(
                items: items,
                pageNumber: pageNum,
                fontFamily: fontFamily,
                textScaler: MediaQuery.textScalerOf(context),
              ),
              arguments: {'page': pageNum, 'canvas_item_count': items.length},
            );
            fontMeasureStopwatch?.stop();
            if (fontMeasureStopwatch != null) {
              final lineCount = items.where((item) => item.isLine).length;
              final tokenCount = items
                  .where((item) => item.isLine && item.lineLayout != null)
                  .fold<int>(0, (sum, item) => sum + item.lineLayout!.tokens.length);
              benchmark.recordTraceSpan(
                name: 'page_font_size_measurement',
                page: pageNum,
                source: 'foreground_render',
                durationUs: fontMeasureStopwatch.elapsedMicroseconds,
                measurement: 'sync_ui_isolate_elapsed',
                details: {
                  'line_count': lineCount,
                  'token_count': tokenCount,
                  'canvas_item_count': items.length,
                  'resolved_font_size': pageFontSize,
                  'text_measure_cache_entries': _horizontalTokenWidthCache.length,
                },
              );
            }

            final structureStopwatch =
                benchmark.isRecording ? (Stopwatch()..start()) : null;
            final Map<int, List<int>> surahVerseLineIndices = {};
            for (int i = 0; i < items.length; i++) {
              if (items[i].isLine) {
                surahVerseLineIndices.putIfAbsent(items[i].surahNumber, () => []).add(i);
              }
            }

            // الاستثناء يبدأ من آخر السور فقط، ولا يعتمد على عدد كلمات السطر الحالي وحده.
            final Map<int, bool> shortSurahFinalLineIsExempt = {};
            for (final entry in surahVerseLineIndices.entries) {
              final surahNumber = entry.key;
              final lineIndices = entry.value;
              if (surahNumber < _kFirstShortSurahNumber ||
                  lineIndices.isEmpty) {
                continue;
              }

              final meta = widget.dynamicIndex.surahs
                  .where((surah) => surah.number == surahNumber)
                  .firstOrNull;
              if (meta == null || pageNum != meta.endPage) continue;

              final finalLine = items[lineIndices.last].lineLayout;
              shortSurahFinalLineIsExempt[surahNumber] =
                  finalLine != null && _countLineWords(finalLine) <= 7;
            }
            structureStopwatch?.stop();
            if (structureStopwatch != null) {
              benchmark.recordTraceSpan(
                name: 'canvas_widget_structure_index',
                page: pageNum,
                source: 'foreground_render',
                durationUs: structureStopwatch.elapsedMicroseconds,
                measurement: 'sync_ui_isolate_elapsed',
                details: {
                  'line_count': surahVerseLineIndices.values.fold<int>(
                    0, (sum, indices) => sum + indices.length,
                  ),
                  'surah_count': surahVerseLineIndices.length,
                  'short_surah_checks': shortSurahFinalLineIsExempt.length,
                },
              );
            }

            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _handleMarginTap,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  child: Container(
                    width: 345.0,
                    height: 550.0,
                    padding: const EdgeInsets.symmetric(horizontal: 9.0, vertical: 4.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: (() {
                        final widgetListStopwatch =
                            benchmark.isRecording ? (Stopwatch()..start()) : null;
                        final pageChildren = List.generate(items.length, (index) {
                        final item = items[index];

                        switch (item.type) {
                          case CanvasItemType.surahHeader:
                            final surahName = surahNamesMap[item.surahNumber] ?? '';
                            return _buildSurahHeaderBanner(
                              surahNumber: item.surahNumber,
                              surahName: surahName,
                              fontFamily: fontFamily,
                              palette: palette,
                            );

                          case CanvasItemType.basmalah:
                            return _buildBasmalahBanner(
                              fontFamily: fontFamily,
                              isBold: isBold,
                              fontSize: pageFontSize,
                            );

                          case CanvasItemType.verseLine:
                            final lineList = surahVerseLineIndices[item.surahNumber] ?? [];
                            final int posInSurah = lineList.indexOf(index);
                            final bool isLastLineInSurah =
                                lineList.isNotEmpty && posInSurah == lineList.length - 1;
                            final bool isPenultimateLineInSurah =
                                lineList.length >= 2 && posInSurah == lineList.length - 2;
                            final bool finalLineIsExempt =
                                shortSurahFinalLineIsExempt[item.surahNumber] ?? false;
                            final bool isShortSurahEnding = finalLineIsExempt &&
                                (isLastLineInSurah ||
                                    (isPenultimateLineInSurah &&
                                        _countLineWords(item.lineLayout!) <= 7));

                            return SizedBox(
                              width: _kMushafLineWidth,
                              height: _kMushafLineHeight,
                              child: _buildHorizontalSingleLine(
                                line: item.lineLayout!,
                                activeSurah: activeSurah,
                                activeAyah: activeAyah,
                                paletteId: paletteId,
                                palette: palette,
                                isAr: isAr,
                                fontFamily: fontFamily,
                                pageNumber: pageNum,
                                pageFontSize: pageFontSize,
                                isShortSurahEnding: isShortSurahEnding,
                                isBold: isBold,
                              ),
                            );
                        }
                        });
                        widgetListStopwatch?.stop();
                        if (widgetListStopwatch != null) {
                          benchmark.recordTraceSpan(
                            name: 'canvas_widget_list_build',
                            page: pageNum,
                            source: 'foreground_render',
                            durationUs: widgetListStopwatch.elapsedMicroseconds,
                            measurement: 'sync_ui_isolate_elapsed',
                            details: {
                              'canvas_item_count': items.length,
                              'child_widget_count': pageChildren.length,
                            },
                          );
                        }
                        return pageChildren;
                      })(),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSurahHeaderBanner({
    required int surahNumber,
    required String surahName,
    required String fontFamily,
    required AppPalette palette,
  }) {
    return Container(
      width: _kMushafLineWidth,
      height: 34.0,
      margin: const EdgeInsets.symmetric(vertical: 2.0),
      alignment: Alignment.center,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          final riwayahId = QuranDbService.instance.activeRiwayah.id;
          final meta = widget.dynamicIndex.surahs
              .where((s) => s.number == surahNumber)
              .firstOrNull;
          if (meta != null) {
            QuranAudioService.instance.playFullSurah(
              surahNumber: surahNumber,
              totalVerses: meta.versesCount,
              riwayahId: riwayahId,
            );
          }
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '«',
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
                color: palette.primary.withValues(alpha: 0.45),
                height: 1.0,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              surahName,
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
                color: palette.dark,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '»',
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
                color: palette.primary.withValues(alpha: 0.45),
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasmalahBanner({
    required String fontFamily,
    required bool isBold,
    required double fontSize,
  }) {
    return SizedBox(
      width: _kMushafLineWidth,
      height: 26.0,
      child: Center(
        child: Text(
          'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
          textDirection: TextDirection.rtl,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            height: 1.0,
            color: AppColors.textPrimary,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontalSingleLine({
    required QuranLineLayout line,
    required int? activeSurah,
    required int? activeAyah,
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required int pageNumber,
    required double pageFontSize,
    required bool isShortSurahEnding,
    required bool isBold,
  }) {
    final tokens = line.tokens;
    if (tokens.isEmpty) {
      return const SizedBox(
        width: _kMushafLineWidth,
        height: _kMushafLineHeight,
      );
    }

    final isFirstTwoPages = pageNumber == 1 || pageNumber == 2;
    final isExemptFromJustification =
        isFirstTwoPages || isShortSurahEnding;
    final markerFontSize = pageFontSize * _kHorizontalAyahMarkerScale;
    final widgets = <Widget>[];

    // Keep the original per-token render tree. RichText/WidgetSpan changed
    // glyph shaping, hit-test geometry and line distribution on real pages.
    for (final token in tokens) {
      final isAyahPlaying =
          activeSurah == token.surahNumber && activeAyah == token.ayahNumber;
      final key = '${token.surahNumber}_${token.ayahNumber}';

      if (token.isAyahMarker) {
        final markerText = NumberFormatterService.format(
          token.text,
          isArabicDigits: true,
        );
        widgets.add(
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleReadingBookmark(
              token.surahNumber,
              token.ayahNumber,
            ),
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Text(
                    markerText,
                    textDirection: TextDirection.rtl,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: markerFontSize,
                      height: 1.0,
                      color: isAyahPlaying
                          ? palette.primary
                          : const Color(0xFF64748B),
                    ),
                  ),
                ),
                if (_activeBookmarks.contains(key))
                  Positioned(
                    top: -5.0,
                    child: SizedBox(
                      width: 4.0,
                      height: 7.5,
                      child: CustomPaint(
                        painter: _BookmarkRibbonPainter(
                          color: palette.primary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      } else {
        widgets.add(
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) =>
                _onAyahTouchDown(token.surahNumber, token.ayahNumber),
            onTapCancel: _onAyahTouchCancel,
            onTapUp: (_) => _onAyahTouchUp(
              token.surahNumber,
              token.ayahNumber,
              palette,
              isAr,
              fontFamily,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 0.5),
              decoration: BoxDecoration(
                color: isAyahPlaying
                    ? palette.primary.withValues(alpha: 0.16)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                token.text,
                textDirection: TextDirection.rtl,
                style: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: pageFontSize,
                  height: 1.0,
                  color: isAyahPlaying
                      ? palette.dark
                      : (activeAyah != null
                          ? const Color(0xFF1E293B).withValues(alpha: 0.35)
                          : const Color(0xFF1E293B)),
                  fontWeight: isAyahPlaying
                      ? FontWeight.bold
                      : (isBold ? FontWeight.bold : FontWeight.normal),
                ),
              ),
            ),
          ),
        );
      }
    }

    if (isExemptFromJustification) {
      return SizedBox(
        width: _kMushafLineWidth,
        height: _kMushafLineHeight,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            textDirection: TextDirection.rtl,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: widgets,
          ),
        ),
      );
    }

    return SizedBox(
      width: _kMushafLineWidth,
      height: _kMushafLineHeight,
      child: Row(
        mainAxisSize: MainAxisSize.max,
        textDirection: TextDirection.rtl,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: widgets,
      ),
    );
  }

  Widget _buildHorizontalSurahsPageViewForVerticalMode({
    required int paletteId,
    required AppPalette palette,
    required String activeFontFamily,
    required double quranFontSize,
    required bool isAr,
    required bool isBold,
  }) {
    return PageView.builder(
      controller: _verticalSurahsPageController,
      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
      itemCount: widget.dynamicIndex.surahs.length,
      onPageChanged: (index) {
        final newSurahNumber = index + 1;
        final newMeta = widget.dynamicIndex.surahs[index];

        var targetPage = newMeta.startPage;
        final cachedAyahs = _surahsAyatCache[newSurahNumber];
        if (cachedAyahs != null && cachedAyahs.isNotEmpty) {
          final visibleAyah = _findFirstVisibleAyah(
            newSurahNumber,
            cachedAyahs,
          );
          if (visibleAyah != null) targetPage = visibleAyah.pageNumber;
        }

        // لا نعيد بناء الشاشة كلها عند تقليب سورة؛ نص السورة قد يحوي مئات الآيات.
        // نحدّث البيانات أولاً ثم نعيد بناء مؤشرات الشريط العلوي وحدها.
        _currentSurahNumber = newSurahNumber;
        _currentSurahMeta = newMeta;
        _currentPageNumber = targetPage;
        _currentJuzNumber = null;
        _pendingScrollTargetAyah = null;
        _readingPositionRevision.value++;

        if (_horizontalPageController.hasClients) {
          _horizontalPageController.jumpToPage(targetPage - 1);
        }
        unawaited(_updateReadingPositionFromPage(
          targetPage,
          preferredSurah: newSurahNumber,
        ));
      },
      itemBuilder: (context, index) {
        final surahNumber = index + 1;
        final surahMeta = widget.dynamicIndex.surahs[index];

        return RepaintBoundary(
          child: FutureBuilder<List<AyahItem>>(
            future: _getSurahAyahsFuture(surahNumber),
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return Center(
                  child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
                );
              }

              final ayahs = snapshot.data!;

              // توجيه فوري نحو الآية المستهدفة بمجرد اكتمال بناء عناصر السورة
              if (surahNumber == _currentSurahNumber && _pendingScrollTargetAyah != null) {
                _scrollToTargetAyahInVerticalMode(_pendingScrollTargetAyah!);
              }

              final scrollController = _surahScrollControllers.putIfAbsent(
                surahNumber,
                () {
                  final controller = ScrollController();
                  controller.addListener(() {
                    if (!controller.hasClients) return;
                    final maxScroll = controller.position.maxScrollExtent;
                    if (maxScroll <= 0) return;

                    // تعطيل تحديث الصفحة المؤقت أثناء حركة التمرير البرمجي المستهدفة
                    if (_pendingScrollTargetAyah != null) return;

                    // Only persist a position anchored to an actually visible ayah.
                    // If the text anchors are not laid out yet, wait for the next scroll.
                    final currentAyah = _findFirstVisibleAyah(surahNumber, ayahs);
                    if (currentAyah == null) return;

                    if (currentAyah.ayahNumber != _currentAyahNumber ||
                        currentAyah.pageNumber != _currentPageNumber ||
                        currentAyah.juzNumber != _currentJuzNumber) {
                      _currentAyahNumber = currentAyah.ayahNumber;
                      _currentPageNumber = currentAyah.pageNumber;
                      _currentJuzNumber = currentAyah.juzNumber;
                      _readingPositionRevision.value++;

                      if (_horizontalPageController.hasClients) {
                        _horizontalPageController.jumpToPage(currentAyah.pageNumber - 1);
                      }
                      _saveReadingSession();
                    }
                  });
                  return controller;
                },
              );

              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _handleMarginTap,
                child: SingleChildScrollView(
                  controller: scrollController,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 88.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 4),
                      Center(
                        child: InkWell(
                          onTap: _playEntireSurah,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Text(
                                  '«',
                                  style: TextStyle(
                                    fontFamily: activeFontFamily,
                                    fontSize: 15.0,
                                    fontWeight: FontWeight.bold,
                                    color: palette.primary.withValues(alpha: 0.45),
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  surahMeta.nameAr,
                                  style: TextStyle(
                                    fontSize: 15.0,
                                    fontWeight: FontWeight.bold,
                                    color: palette.dark,
                                    fontFamily: activeFontFamily,
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '»',
                                  style: TextStyle(
                                    fontFamily: activeFontFamily,
                                    fontSize: 15.0,
                                    fontWeight: FontWeight.bold,
                                    color: palette.primary.withValues(alpha: 0.45),
                                    height: 1.0,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (surahNumber != 9) ...[
                        Center(
                          child: Text(
                            'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              fontFamily: activeFontFamily,
                              fontSize: quranFontSize * 0.88,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      _buildJustifiedAyahsFlow(
                        ayahs: ayahs,
                        paletteId: paletteId,
                        palette: palette,
                        fontFamily: activeFontFamily,
                        fontSize: quranFontSize,
                        isAr: isAr,
                        isBold: isBold,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildJustifiedAyahsFlow({
    required List<AyahItem> ayahs,
    required int paletteId,
    required AppPalette palette,
    required String fontFamily,
    required double fontSize,
    required bool isAr,
    required bool isBold,
  }) {
    final double markerFontSize = fontSize * 1.16;

    return ValueListenableBuilder<int?>(
      valueListenable: QuranAudioService.instance.activeAyahNotifier,
      builder: (context, audioAyah, _) {
        final spans = <InlineSpan>[];

        for (final ayah in ayahs) {
          final cleanText = ayah.text.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '').trim();

          final isAudioPlaying = audioAyah != null &&
              QuranAudioService.instance.currentSurah == ayah.surahNumber &&
              audioAyah == ayah.ayahNumber;

          // مفتاح مركب فريد يربط رقم السورة والآية معاً لضمان دقة التمرير والعلامات
          final keyStr = '${ayah.surahNumber}_${ayah.ayahNumber}';
          final hasReadingBookmark = _activeBookmarks.contains(keyStr);
          final anchorKey = _ayahKeys.putIfAbsent(keyStr, () => GlobalKey());

          final textRecognizer = _textRecognizers.putIfAbsent(
            keyStr,
            () {
              final r = TapGestureRecognizer();
              r.onTapDown = (_) {
                _onAyahTouchDown(ayah.surahNumber, ayah.ayahNumber);
              };
              r.onTapCancel = _onAyahTouchCancel;
              r.onTapUp = (_) {
                _onAyahTouchUp(ayah.surahNumber, ayah.ayahNumber, palette, isAr, fontFamily);
              };
              return r;
            },
          );

          spans.add(
            WidgetSpan(
              child: SizedBox(
                key: anchorKey,
                width: 0,
                height: 0,
              ),
            ),
          );

          spans.add(
            TextSpan(
              text: cleanText,
              recognizer: textRecognizer,
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: fontSize,
                height: 1.80,
                color: isAudioPlaying
                    ? const Color(0xFF0F172A)
                    : (audioAyah != null
                        ? const Color(0xFF1E293B).withValues(alpha: 0.35)
                        : const Color(0xFF1E293B)),
                fontWeight: isAudioPlaying
                    ? FontWeight.bold
                    : (isBold ? FontWeight.bold : FontWeight.normal),
              ),
            ),
          );

          // Hair spaces keep the marker close to its ayah without letting
          // WidgetSpan's bidi placeholder reorder neighbouring verse numbers.
          spans.add(const TextSpan(text: '\u200A'));

          final ayahNumStr = NumberFormatterService.format(
            ayah.ayahNumber.toString(),
            isArabicDigits: true,
          );
          final markerRecognizer = _markerRecognizers.putIfAbsent(
            keyStr,
            () => TapGestureRecognizer(),
          )..onTap = () => _toggleReadingBookmark(
                ayah.surahNumber,
                ayah.ayahNumber,
              );

          spans.add(
            TextSpan(
              text: ayahNumStr,
              recognizer: markerRecognizer,
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: markerFontSize,
                height: 1.0,
                color: isAudioPlaying ? palette.primary : const Color(0xFF64748B),
              ),
            ),
          );

          // Keep bookmark state visible without introducing another inline
          // widget placeholder into the right-to-left verse-number sequence.
          if (hasReadingBookmark) {
            spans.add(
              TextSpan(
                text: '•',
                style: TextStyle(
                  fontFamily: 'PlaypenSansArabic',
                  fontSize: 5.5,
                  height: 1.0,
                  color: palette.primary,
                ),
              ),
            );
          }

          spans.add(const TextSpan(text: '\u200A'));
        }

        return Text.rich(
          TextSpan(children: spans),
          textAlign: TextAlign.justify,
          textDirection: TextDirection.rtl,
        );
      },
    );
  }

  Widget _buildFloatingAudioCapsule(
    BuildContext context,
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    final double capsuleHeight = _isRangeActive ? 68.0 : 48.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      height: capsuleHeight,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: palette.cardGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(_isRangeActive ? 18 : 24),
        boxShadow: [
          BoxShadow(
            color: palette.primary.withValues(alpha: 0.32),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_isRangeActive ? 18 : 24),
        child: _isRangeActive
            ? _buildRangeCapsuleContent(palette, isAr, isArabicDigits)
            : (_isSpeedScrubberActive
                ? _buildSpeedScrubberContent(palette, isArabicDigits)
                : _buildStandardAudioBarContent(palette, isAr, isArabicDigits)),
      ),
    );
  }

  Widget _buildStandardAudioBarContent(
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SizedBox(
        height: 48,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: QuranAudioService.instance.playbackRateNotifier,
              builder: (context, rate, _) {
                final String speedLabel =
                    '${NumberFormatterService.format(rate.toStringAsFixed(1), isArabicDigits: isArabicDigits)}x';

                return InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    setState(() {
                      _isSpeedScrubberActive = true;
                    });
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      speedLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'PlaypenSansArabic',
                      ),
                    ),
                  ),
                );
              },
            ),

            Row(
              textDirection: TextDirection.ltr,
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded, size: 24, color: Colors.white),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  constraints: const BoxConstraints(),
                  splashRadius: 18,
                  tooltip: isAr ? 'الآية التالية' : 'Next verse',
                  onPressed: () async {
                    HapticFeedback.selectionClick();
                    await QuranAudioService.instance.playNextAyah(
                      maxVersesInSurah: _currentSurahMeta.versesCount,
                    );
                  },
                ),
                const SizedBox(width: 4),

                ValueListenableBuilder<bool>(
                  valueListenable: QuranAudioService.instance.isPlayingNotifier,
                  builder: (context, isPlaying, _) {
                    return ValueListenableBuilder<bool>(
                      valueListenable: QuranAudioService.instance.isBufferingNotifier,
                      builder: (context, isBuffering, _) {
                        if (isBuffering) {
                          return const Padding(
                            padding: EdgeInsets.all(6.0),
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            ),
                          );
                        }

                        return InkWell(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            if (isPlaying) {
                              QuranAudioService.instance.pause();
                            } else {
                              if (QuranAudioService.instance.currentAyah != null) {
                                QuranAudioService.instance.resume();
                              } else {
                                final riwayahId = QuranDbService.instance.activeRiwayah.id;
                                QuranAudioService.instance.playAyah(
                                  surahNumber: _currentSurahNumber,
                                  ayahNumber: 1,
                                  riwayahId: riwayahId,
                                );
                              }
                            }
                          },
                          borderRadius: BorderRadius.circular(20),
                          child: Padding(
                            padding: const EdgeInsets.all(6.0),
                            child: Icon(
                              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              size: 28,
                              color: Colors.white,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(width: 4),

                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded, size: 24, color: Colors.white),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  constraints: const BoxConstraints(),
                  splashRadius: 18,
                  tooltip: isAr ? 'الآية السابقة' : 'Previous verse',
                  onPressed: () async {
                    HapticFeedback.selectionClick();
                    await QuranAudioService.instance.playPreviousAyah();
                  },
                ),
              ],
            ),

            IconButton(
              icon: const Icon(Icons.repeat_rounded, size: 21, color: Colors.white),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              splashRadius: 16,
              tooltip: isAr ? 'تحديد النطاق' : 'Range',
              onPressed: _openInlineRangeMode,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpeedScrubberContent(AppPalette palette, bool isArabicDigits) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(
        height: 48,
        child: Row(
          textDirection: TextDirection.ltr,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildSpeedCircleButton(
              icon: Icons.replay_rounded,
              onTap: () {
                HapticFeedback.selectionClick();
                QuranAudioService.instance.setPlaybackRate(1.0);
              },
            ),

            _buildSpeedCircleButton(
              icon: Icons.remove_rounded,
              onTap: () {
                final current = QuranAudioService.instance.playbackRate;
                final next = double.parse((current - 0.1).clamp(0.25, 2.0).toStringAsFixed(1));
                if (next != current) {
                  HapticFeedback.selectionClick();
                  QuranAudioService.instance.setPlaybackRate(next);
                }
              },
            ),

            ValueListenableBuilder<double>(
              valueListenable: QuranAudioService.instance.playbackRateNotifier,
              builder: (context, rate, _) {
                final rateFormatted = NumberFormatterService.format(
                  rate.toStringAsFixed(1),
                  isArabicDigits: isArabicDigits,
                );

                return Container(
                  width: 66,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 5,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${rateFormatted}x',
                    style: TextStyle(
                      color: palette.dark,
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'PlaypenSansArabic',
                    ),
                  ),
                );
              },
            ),

            _buildSpeedCircleButton(
              icon: Icons.add_rounded,
              onTap: () {
                final current = QuranAudioService.instance.playbackRate;
                final next = double.parse((current + 0.1).clamp(0.25, 2.0).toStringAsFixed(1));
                if (next != current) {
                  HapticFeedback.selectionClick();
                  QuranAudioService.instance.setPlaybackRate(next);
                }
              },
            ),

            _buildSpeedCircleButton(
              icon: Icons.close_rounded,
              onTap: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _isSpeedScrubberActive = false;
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRangeCapsuleContent(
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 6.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            children: [
              Text(
                isAr ? 'من' : 'From',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 5),
              _buildInlineAyahInputField(
                controller: _rangeFromController,
                focusNode: _rangeFromFocusNode,
                palette: palette,
              ),

              const SizedBox(width: 10),

              Text(
                isAr ? 'إلى' : 'To',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 5),
              _buildInlineAyahInputField(
                controller: _rangeToController,
                focusNode: _rangeToFocusNode,
                palette: palette,
              ),

              const Spacer(),

              InkWell(
                onTap: _confirmAndPlayRange,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: palette.primary,
                    size: 22,
                  ),
                ),
              ),

              const SizedBox(width: 8),

              InkWell(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() {
                    _isRangeActive = false;
                  });
                },
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),

          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildInlineStepper(
                label: isAr ? 'الآية' : 'Verse',
                count: _rangeVerseRepeat,
                isArabicDigits: isArabicDigits,
                onDecrement: () {
                  if (_rangeVerseRepeat > 1) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeVerseRepeat--);
                  }
                },
                onIncrement: () {
                  if (_rangeVerseRepeat < 20) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeVerseRepeat++);
                  }
                },
              ),

              _buildInlineStepper(
                label: isAr ? 'النطاق' : 'Range',
                count: _rangeRangeRepeat,
                isArabicDigits: isArabicDigits,
                onDecrement: () {
                  if (_rangeRangeRepeat > 1) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeRangeRepeat--);
                  }
                },
                onIncrement: () {
                  if (_rangeRangeRepeat < 20) {
                    HapticFeedback.selectionClick();
                    setState(() => _rangeRangeRepeat++);
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInlineAyahInputField({
    required TextEditingController controller,
    required FocusNode focusNode,
    required AppPalette palette,
  }) {
    return Container(
      width: 44,
      height: 26,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: focusNode.hasFocus ? Colors.white : Colors.white.withValues(alpha: 0.35),
          width: 1.0,
        ),
      ),
      alignment: Alignment.center,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        showCursor: false,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3),
        ],
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
        decoration: const InputDecoration(
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
        ),
        onChanged: (val) {
          final parsed = int.tryParse(val.trim());
          if (parsed != null && parsed > _currentSurahMeta.versesCount) {
            controller.text = _currentSurahMeta.versesCount.toString();
            controller.selection = TextSelection.fromPosition(
              TextPosition(offset: controller.text.length),
            );
          }
        },
      ),
    );
  }

  Widget _buildInlineStepper({
    required String label,
    required int count,
    required bool isArabicDigits,
    required VoidCallback onDecrement,
    required VoidCallback onIncrement,
  }) {
    final countStr = NumberFormatterService.format(
      count.toString(),
      isArabicDigits: isArabicDigits,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 12.0,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 6),
        InkWell(
          onTap: count > 1 ? onDecrement : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: count > 1 ? 0.22 : 0.10),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.remove_rounded,
              color: count > 1 ? Colors.white : Colors.white38,
              size: 15,
            ),
          ),
        ),
        Container(
          constraints: const BoxConstraints(minWidth: 24),
          alignment: Alignment.center,
          child: Text(
            countStr,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.0,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
            ),
          ),
        ),
        InkWell(
          onTap: count < 20 ? onIncrement : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: count < 20 ? 0.22 : 0.10),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.add_rounded,
              color: count < 20 ? Colors.white : Colors.white38,
              size: 15,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSpeedCircleButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.20),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}


