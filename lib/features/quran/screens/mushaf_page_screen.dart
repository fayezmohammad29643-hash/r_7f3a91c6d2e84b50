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
import 'package:flutter_svg/flutter_svg.dart';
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
import '../models/quran_horizontal_typography.dart';
import '../models/quran_page_layout_model.dart';
import '../models/quran_surah_index.dart';
import '../models/quran_ayah_range_input.dart';
import '../widgets/ayah_attachments_dialog.dart';
import '../widgets/quran_repeat_stepper.dart';
import 'mushaf_settings_screen.dart';

const String _mushafBackRtlIconSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48" fill="none" stroke="#5b7089" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2" width="44" height="44" rx="10" stroke-width="1.8"/><path d="M20 15L29 24L20 33" stroke-width="2.5"/></svg>
''';

const String _mushafBackLtrIconSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48" fill="none" stroke="#5b7089" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2" width="44" height="44" rx="10" stroke-width="1.8"/><path d="M28 15L19 24L28 33" stroke-width="2.5"/></svg>
''';

const String _mushafSettingsIconSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48"><rect width="48" height="48" rx="12" fill="#5b7089"/><path fill="#f3f7f6" fill-rule="evenodd" transform="translate(20 27)" d="M-1.53-6.83L-1.25-9.92L1.25-9.92L1.53-6.83L3.75-5.91L6.13-7.9L7.9-6.13L5.91-3.75L6.83-1.53L9.92-1.25L9.92 1.25L6.83 1.53L5.91 3.75L7.9 6.13L6.13 7.9L3.75 5.91L1.53 6.83L1.25 9.92L-1.25 9.92L-1.53 6.83L-3.75 5.91L-6.13 7.9L-7.9 6.13L-5.91 3.75L-6.83 1.53L-9.92 1.25L-9.92-1.25L-6.83-1.53L-5.91-3.75L-7.9-6.13L-6.13-7.9L-3.75-5.91Z M-3 0a3 3 0 1 0 6 0a3 3 0 1 0-6 0Z"/><path fill="#f3f7f6" fill-rule="evenodd" transform="translate(32 16)" d="M-1.3-4.31L-1.15-6.4L1.15-6.4L1.3-4.31L3.08-3.28L4.96-4.2L6.12-2.2L4.38-1.03L4.38 1.03L6.12 2.2L4.96 4.2L3.08 3.28L1.3 4.31L1.15 6.4L-1.15 6.4L-1.3 4.31L-3.08 3.28L-4.96 4.2L-6.12 2.2L-4.38 1.03L-4.38-1.03L-6.12-2.2L-4.96-4.2L-3.08-3.28Z M-2 0a2 2 0 1 0 4 0a2 2 0 1 0-4 0Z"/></svg>
''';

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
  static const double _kMushafLineWidth =
      QuranHorizontalTypography.lineContentWidth;
  static const double _kMushafLineHeight = 26.0;

  // يمنع تكرار تسجيل سياسة الخط الموحدة لكل صفحة أثناء جلسة القياس.
  // Trace each page once per benchmark run, not once for the lifetime of the screen.
  final Set<String> _horizontalTypographyTracePages = {};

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
        if (mounted) setState(() {});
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
        if (mounted) setState(() {});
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
    final cacheLocale = surahNamesMap[1] ?? 'ar';
    final cacheKey = '${riwayahId}_${cacheLocale}_$pageNumber';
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
      final benchmark = QuranHorizontalBenchmark.instance;
      final pagePreparePerfettoSpan = await benchmark.beginPerfettoSpan(
        name: 'quran.page_prepare', page: pageNumber, source: 'foreground',
        requestId: 'canvas-$cacheKey', details: {'riwayah': riwayahId},
      );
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
        final layoutPerfettoSpan = await benchmark.beginPerfettoSpan(
          name: 'quran.layout_canvas_build', page: pageNumber,
          source: 'foreground', requestId: 'canvas-$cacheKey',
        );
        late final List<QuranPageCanvasItem> items;
        try {
          items = await QuranLayoutService.instance.getPageCanvasItems(
            pageNumber: pageNumber, pageAyahs: pageAyahs, riwayahId: riwayahId,
            surahNamesMap: surahNamesMap,
          );
        } finally {
          await benchmark.endPerfettoSpan(layoutPerfettoSpan);
        }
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
        await benchmark.endPerfettoSpan(pagePreparePerfettoSpan);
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
    final totalVerses = _currentSurahMeta.versesCount;
    final isArabicDigits = context.read<SettingsProvider>().isArabicDigits;

    _rangeFromAyah = QuranAyahRangeInput.normalize(
      _rangeFromController.text,
      fallback: _rangeFromAyah,
      maximum: totalVerses,
    );
    _rangeToAyah = QuranAyahRangeInput.normalize(
      _rangeToController.text,
      fallback: _rangeToAyah,
      maximum: totalVerses,
    );

    _rangeFromController.text = QuranAyahRangeInput.format(
      _rangeFromAyah,
      isArabicDigits: isArabicDigits,
    );
    _rangeToController.text = QuranAyahRangeInput.format(
      _rangeToAyah,
      isArabicDigits: isArabicDigits,
    );
    if (mounted) setState(() {});
  }

  void _triggerPrefetchForSurroundings(int page) {
    final riwayahId = QuranDbService.instance.activeRiwayah.id;

    // Use one prefetch pipeline for each adjacent page. The full-canvas Future
    // below is shared with PageView and fills the widget cache. Starting the
    // lower-level specs-only prefetch here first creates a second request for
    // the same page; the foreground canvas request then waits on that Future
    // without gaining any additional prepared UI content.
    final isAr = context.read<SettingsProvider>().languageCode == 'ar';
    final Map<int, String> surahNamesMap = {
      for (final s in widget.dynamicIndex.surahs)
        s.number: isAr ? s.nameAr : s.nameEn,
    };

    // Prepare only the immediate previous and next canvases. PageView reuses
    // the same in-flight Future or the completed canvas cache when it builds.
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
    final isArabicDigits = context.read<SettingsProvider>().isArabicDigits;
    _rangeFromController.text = QuranAyahRangeInput.format(
      _rangeFromAyah,
      isArabicDigits: isArabicDigits,
    );
    _rangeToController.text = QuranAyahRangeInput.format(
      _rangeToAyah,
      isArabicDigits: isArabicDigits,
    );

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
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 6.0),
              decoration: const BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: AppColors.borderLight,
                    width: 0.6,
                  ),
                ),
              ),
              child: Directionality(
                textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                child: Row(
                  children: [
                    Tooltip(
                      message: isAr ? 'خروج' : 'Back',
                      child: InkWell(
                        key: const ValueKey('mushaf.header.back'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () async {
                          await _clearReadingSessionOnExit();
                          QuranAudioService.instance.stop();
                          if (context.mounted) Navigator.pop(context);
                        },
                        child: SvgPicture.string(
                          isAr
                              ? _mushafBackRtlIconSvg
                              : _mushafBackLtrIconSvg,
                          width: 32,
                          height: 32,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final nameMaxWidth =
                              (constraints.maxWidth - 70).clamp(24.0, 112.0);
                          return Center(
                            child: Directionality(
                              textDirection: isAr
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: nameMaxWidth,
                                    ),
                                    child: InkWell(
                                      onTap: _playEntireSurah,
                                      borderRadius: BorderRadius.circular(4),
                                      child: Center(
                                        child: ValueListenableBuilder<int>(
                                          valueListenable:
                                              _readingPositionRevision,
                                          builder: (context, _, __) => Text(
                                            isAr
                                                ? _currentSurahMeta.nameAr
                                                : _currentSurahMeta.nameEn,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: headerStyle,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  _buildHeaderDivider(),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: _playEntirePage,
                                    borderRadius: BorderRadius.circular(4),
                                    child: SizedBox(
                                      width: 24,
                                      child: Center(
                                        child: ValueListenableBuilder<int>(
                                          valueListenable:
                                              _readingPositionRevision,
                                          builder: (context, _, __) => Text(
                                            NumberFormatterService.format(
                                              _currentPageNumber.toString(),
                                              isArabicDigits: isArabicDigits,
                                            ),
                                            maxLines: 1,
                                            textAlign: TextAlign.center,
                                            style: headerStyle,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  _buildHeaderDivider(),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: _currentJuzNumber == null
                                        ? null
                                        : _playEntireJuz,
                                    borderRadius: BorderRadius.circular(4),
                                    child: SizedBox(
                                      width: 24,
                                      child: Center(
                                        child: ValueListenableBuilder<int>(
                                          valueListenable:
                                              _readingPositionRevision,
                                          builder: (context, _, __) {
                                            final juzNumber = _currentJuzNumber;
                                            return Text(
                                              juzNumber == null
                                                  ? '—'
                                                  : NumberFormatterService.format(
                                                      juzNumber.toString(),
                                                      isArabicDigits:
                                                          isArabicDigits,
                                                    ),
                                              maxLines: 1,
                                              textAlign: TextAlign.center,
                                              style: headerStyle,
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (quranHorizontalBenchmarkEnabled && isHorizontal)
                      SizedBox(
                        width: 30,
                        height: 36,
                        child: IconButton(
                          icon: const Icon(
                            Icons.speed_rounded,
                            size: 16,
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
                              builder: (_) =>
                                  const QuranHorizontalBenchmarkOverlay(),
                            );
                          },
                        ),
                      ),
                    if (isHorizontal) ...[
                      SizedBox(
                        width: 30,
                        child: _buildLayoutDownloadControl(
                          riwayahId: activeRiwayah.id,
                          pageNumber: _currentPageNumber,
                          palette: palette,
                          isAr: isAr,
                        ),
                      ),
                      const SizedBox(width: 2),
                    ],
                    Tooltip(
                      message: isAr ? 'الإعدادات' : 'Settings',
                      child: InkWell(
                        key: const ValueKey('mushaf.header.settings'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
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
                        child: SvgPicture.string(
                          _mushafSettingsIconSvg,
                          width: 32,
                          height: 32,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ],
                ),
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
          width: 30,
          height: 30,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!complete)
                SizedBox(
                  width: 26,
                  height: 26,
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
                icon: Icon(icon, size: 16, color: palette.primary),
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
      for (final s in widget.dynamicIndex.surahs)
        s.number: isAr ? s.nameAr : s.nameEn,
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
    final benchmark = QuranHorizontalBenchmark.instance;
    final lineIndexStopwatch =
        benchmark.isRecording ? (Stopwatch()..start()) : null;
    final Map<int, int> lastLineIndexBySurah = {};
    final Map<int, int> penultimateLineIndexBySurah = {};
    var verseLineCount = 0;

    // Keep only the final two line positions per surah. A single forward pass
    // avoids the old per-line indexOf lookup while preserving the same rule.
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      if (!item.isLine) continue;

      verseLineCount++;
      final surahNumber = item.surahNumber;
      final previousLastIndex = lastLineIndexBySurah[surahNumber];
      if (previousLastIndex != null) {
        penultimateLineIndexBySurah[surahNumber] = previousLastIndex;
      }
      lastLineIndexBySurah[surahNumber] = index;
    }

    // Only the ending page of short surahs can use the short-line exception.
    final Map<int, int> shortSurahEndPageByNumber = {};
    final Map<int, int> shortSurahFinalLineWordCountByNumber = {};
    for (final entry in lastLineIndexBySurah.entries) {
      final surahNumber = entry.key;
      if (surahNumber < QuranHorizontalTypography.firstShortSurahNumber) {
        continue;
      }

      final meta = widget.dynamicIndex.surahs
          .where((surah) => surah.number == surahNumber)
          .firstOrNull;
      if (meta == null || pageNum != meta.endPage) continue;

      final finalLine = items[entry.value].lineLayout;
      if (finalLine == null) continue;
      shortSurahEndPageByNumber[surahNumber] = meta.endPage;
      shortSurahFinalLineWordCountByNumber[surahNumber] =
          _countLineWords(finalLine);
    }
    lineIndexStopwatch?.stop();
    if (lineIndexStopwatch != null) {
      benchmark.recordTraceSpan(
        name: 'canvas_line_alignment_index',
        page: pageNum,
        source: 'foreground_render',
        durationUs: lineIndexStopwatch.elapsedMicroseconds,
        measurement: 'sync_ui_isolate_elapsed',
        details: {
          'verse_line_count': verseLineCount,
          'surah_count': lastLineIndexBySurah.length,
          'short_surah_endings_checked':
              shortSurahFinalLineWordCountByNumber.length,
        },
      );
    }

    return ValueListenableBuilder<int?>(
      valueListenable: QuranAudioService.instance.activeSurahNotifier,
      builder: (context, activeSurah, _) {
        return ValueListenableBuilder<int?>(
          valueListenable: QuranAudioService.instance.activeAyahNotifier,
          builder: (context, activeAyah, _) {
            const pageFontSize = QuranHorizontalTypography.designFontSize;

            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _handleMarginTap,
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final designSize = QuranHorizontalTypography.designCanvasSize;
                    final scale = QuranHorizontalTypography.scaleToFit(
                      Size(constraints.maxWidth, constraints.maxHeight),
                    );
                    final typographyTraceKey =
                        '${benchmark.completedRuns + 1}:$pageNum';
                    if (benchmark.isRecording &&
                        _horizontalTypographyTracePages.add(typographyTraceKey)) {
                      benchmark.recordTraceSpan(
                        name: 'horizontal_typography_policy',
                        page: pageNum,
                        source: 'foreground_render',
                        durationUs: 0,
                        measurement: 'configuration',
                        outcome: 'applied',
                        details: {
                          'run_number': benchmark.completedRuns + 1,
                          'font_size_scope': 'all_horizontal_pages',
                          'design_font_size': pageFontSize,
                          'line_content_width': _kMushafLineWidth,
                          'page_scale': scale,
                          'scaled_font_size': pageFontSize * scale,
                          'design_canvas_width': designSize.width,
                          'design_canvas_height': designSize.height,
                          'per_page_text_measurement': false,
                        },
                      );
                    }
                    return SizedBox(
                      width: designSize.width * scale,
                      height: designSize.height * scale,
                      child: FittedBox(
                        fit: BoxFit.fill,
                        alignment: Alignment.center,
                        child: Container(
                          width: designSize.width,
                          height: designSize.height,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9.0,
                            vertical: 4.0,
                          ),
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
                                    final surahName =
                                        surahNamesMap[item.surahNumber] ?? '';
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
                                    final isLastLineInSurah =
                                        lastLineIndexBySurah[item.surahNumber] ==
                                            index;
                                    final isPenultimateLineInSurah =
                                        penultimateLineIndexBySurah[
                                                item.surahNumber] ==
                                            index;
                                    final currentLineWordCount =
                                        isPenultimateLineInSurah
                                            ? _countLineWords(item.lineLayout!)
                                            : 0;
                                    final isShortSurahEnding =
                                        QuranHorizontalTypography
                                            .isShortSurahEndingLine(
                                      pageNumber: pageNum,
                                      surahNumber: item.surahNumber,
                                      surahEndPage:
                                          shortSurahEndPageByNumber[
                                                  item.surahNumber] ??
                                              -1,
                                      isLastLineInSurah: isLastLineInSurah,
                                      isPenultimateLineInSurah:
                                          isPenultimateLineInSurah,
                                      currentLineWordCount:
                                          currentLineWordCount,
                                      finalLineWordCount:
                                          shortSurahFinalLineWordCountByNumber[
                                                  item.surahNumber] ??
                                              QuranHorizontalTypography
                                                  .maxCenteredEndingLineWords +
                                                  1,
                                    );
                                    final centerLine =
                                        QuranHorizontalTypography
                                            .shouldCenterVerseLine(
                                      pageNumber: pageNum,
                                      isShortSurahEnding: isShortSurahEnding,
                                    );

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
                                        pageFontSize: pageFontSize,
                                        centerLine: centerLine,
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
                                  durationUs:
                                      widgetListStopwatch.elapsedMicroseconds,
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
                    );
                  },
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
                fontSize: 13.5,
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

  int _countLineWords(QuranLineLayout line) =>
      line.tokens.where((token) => token.isWord).length;

  Widget _buildHorizontalSingleLine({
    required QuranLineLayout line,
    required int? activeSurah,
    required int? activeAyah,
    required int paletteId,
    required AppPalette palette,
    required bool isAr,
    required String fontFamily,
    required double pageFontSize,
    required bool centerLine,
    required bool isBold,
  }) {
    final tokens = line.tokens;
    if (tokens.isEmpty) {
      return const SizedBox(
        width: _kMushafLineWidth,
        height: _kMushafLineHeight,
      );
    }

    final markerFontSize = pageFontSize * QuranHorizontalTypography.ayahMarkerScale;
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

    if (centerLine) {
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
                            child: Directionality(
                              textDirection:
                                  isAr ? TextDirection.rtl : TextDirection.ltr,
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
                                  isAr ? surahMeta.nameAr : surahMeta.nameEn,
                                  textDirection:
                                      isAr ? TextDirection.rtl : TextDirection.ltr,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold,
                                    color: palette.dark,
                                    fontFamily: isAr ? activeFontFamily : null,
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
                      ),
                      const SizedBox(height: 8),
                      if (surahNumber != 9) ...[
                        Center(
                          child: Text(
                            'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              fontFamily: activeFontFamily,
                              fontSize: quranFontSize,
                              fontWeight:
                                  isBold ? FontWeight.bold : FontWeight.normal,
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
    final double capsuleHeight = _isRangeActive ? 166.0 : 48.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      height: capsuleHeight,
      // Reuse the active palette gradient for both the player and range UI,
      // so changing themes updates the entire control surface consistently.
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: palette.cardGradient,
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(_isRangeActive ? 20 : 24),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.24),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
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
                  key: const ValueKey('quran.audio.next_ayah'),
                  // Next ayah is leftward in the right-to-left Quran reading flow.
                  icon: SvgPicture.asset(
                    'assets/icons/quran_audio_previous.svg',
                    width: 16,
                    height: 16,
                    colorFilter: ColorFilter.mode(
                      Colors.white,
                      BlendMode.srcIn,
                    ),
                  ),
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
                          return Padding(
                            padding: const EdgeInsets.all(6.0),
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2, color: palette.primary),
                            ),
                          );
                        }

                        return InkWell(
                          key: const ValueKey('quran.audio.play_pause'),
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
                            child: isPlaying
                                ? SvgPicture.asset(
                                    'assets/icons/quran_audio_pause.svg',
                                    width: 18,
                                    height: 18,
                                    colorFilter: ColorFilter.mode(
                                      Colors.white,
                                      BlendMode.srcIn,
                                    ),
                                  )
                                : Icon(
                                    Icons.play_arrow_rounded,
                                    size: 18,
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
                  key: const ValueKey('quran.audio.previous_ayah'),
                  // Previous ayah is rightward in the right-to-left reading flow.
                  icon: SvgPicture.asset(
                    'assets/icons/quran_audio_next.svg',
                    width: 16,
                    height: 16,
                    colorFilter: ColorFilter.mode(
                      Colors.white,
                      BlendMode.srcIn,
                    ),
                  ),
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
              key: const ValueKey('quran.audio.range'),
              icon: SvgPicture.asset(
                'assets/icons/quran_audio_repeat.svg',
                width: 21,
                height: 21,
                colorFilter: ColorFilter.mode(
                  Colors.white,
                  BlendMode.srcIn,
                ),
              ),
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
                    color: AppColors.cardSurface,
                    border: Border.all(color: AppColors.borderLight),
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            children: [
              Expanded(
                child: Text(
                  isAr ? 'نطاق التلاوة' : 'Recitation range',
                  textAlign: isAr ? TextAlign.right : TextAlign.left,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _buildRangeActionButton(
                key: const ValueKey('quran.range.play'),
                icon: Icons.play_arrow_rounded,
                color: palette.primary,
                tooltip: isAr ? 'بدء تلاوة النطاق' : 'Play selected range',
                onTap: _confirmAndPlayRange,
              ),
              const SizedBox(width: 7),
              _buildRangeActionButton(
                key: const ValueKey('quran.range.close'),
                icon: Icons.close_rounded,
                color: palette.primary,
                tooltip: isAr ? 'إغلاق النطاق' : 'Close range',
                onTap: () {
                  HapticFeedback.lightImpact();
                  FocusScope.of(context).unfocus();
                  setState(() {
                    _isRangeActive = false;
                  });
                },
                size: 30,
                iconSize: 17,
              ),
            ],
          ),
          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            children: [
              Expanded(
                child: _buildInlineAyahInputField(
                  label: isAr ? 'من' : 'From',
                  controller: _rangeFromController,
                  focusNode: _rangeFromFocusNode,
                  palette: palette,
                  isArabicDigits: isArabicDigits,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInlineAyahInputField(
                  label: isAr ? 'إلى' : 'To',
                  controller: _rangeToController,
                  focusNode: _rangeToFocusNode,
                  palette: palette,
                  isArabicDigits: isArabicDigits,
                ),
              ),
            ],
          ),
          Row(
            textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              QuranRepeatStepper(
                label: isAr ? 'الآية' : 'Verse',
                value: _rangeVerseRepeat,
                isArabicDigits: isArabicDigits,
                compact: true,
                labelAbove: true,
                labelOnDarkBackground: true,
                palette: palette,
                onChanged: (value) => setState(() => _rangeVerseRepeat = value),
              ),
              QuranRepeatStepper(
                label: isAr ? 'النطاق' : 'Range',
                value: _rangeRangeRepeat,
                isArabicDigits: isArabicDigits,
                compact: true,
                labelAbove: true,
                labelOnDarkBackground: true,
                palette: palette,
                onChanged: (value) => setState(() => _rangeRangeRepeat = value),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRangeActionButton({
    required Key key,
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onTap,
    double size = 34,
    double iconSize = 21,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(size / 2),
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: AppColors.cardSurface,
            shape: BoxShape.circle,
            border: Border.all(
              color: color.withValues(alpha: 0.22),
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: color, size: iconSize),
        ),
      ),
    );
  }

  Widget _buildInlineAyahInputField({
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required AppPalette palette,
    required bool isArabicDigits,
  }) {
    final fieldKey = identical(controller, _rangeFromController)
        ? const ValueKey('quran.range.from')
        : const ValueKey('quran.range.to');

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: focusNode.hasFocus ? palette.primary : AppColors.borderLight,
          width: focusNode.hasFocus ? 1.5 : 1,
        ),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: palette.dark,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: fieldKey,
              controller: controller,
              focusNode: focusNode,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              textAlign: TextAlign.center,
              showCursor: true,
              cursorColor: palette.primary,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩]')),
                LengthLimitingTextInputFormatter(3),
              ],
              style: TextStyle(
                color: palette.dark,
                fontSize: 17,
                fontWeight: FontWeight.bold,
                fontFamily: 'monospace',
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                counterText: '',
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (value) {
                final parsed = QuranAyahRangeInput.tryParse(value);
                if (parsed == null) return;

                final bounded = parsed
                    .clamp(1, _currentSurahMeta.versesCount)
                    .toInt();
                if (identical(controller, _rangeFromController)) {
                  _rangeFromAyah = bounded;
                } else {
                  _rangeToAyah = bounded;
                }

                if (bounded != parsed) {
                  final correctedText = QuranAyahRangeInput.format(
                    bounded,
                    isArabicDigits: isArabicDigits,
                  );
                  controller.value = TextEditingValue(
                    text: correctedText,
                    selection: TextSelection.collapsed(
                      offset: correctedText.length,
                    ),
                  );
                }
              },
              onSubmitted: (_) => focusNode.unfocus(),
            ),
          ),
        ],
      ),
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
          color: AppColors.cardSurface,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.borderLight),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: AppColors.textPrimary, size: 20),
      ),
    );
  }
}


