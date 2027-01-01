// ============================================================================
// FILE: lib/features/quran/models/quran_page_layout_model.dart
// Description: نموذج ومحرك اللوح المصحفي الموحد فائق السلاسة (Smooth Canvas Flow Engine)
// التعديلات الهندسية:
// 1. إضافة تخزين محلي موثق للصفحات وتنزيل اختياري صريح للعمل دون اتصال.
// 2. ترقية نظام التحميل الاستباقي (Sliding Window Prefetcher) ليكون غير حاجز نهائياً للـ UI.
// 3. الحفاظ الصارم على نماذج السطور والكلمات والبسملات وضوابط الفاتحة والتوبة.
// ============================================================================

import 'dart:async';
import 'dart:io';
import '../../../core/diagnostics/quran_horizontal_benchmark.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/quran_layout_directory_cache.dart';
import '../services/quran_layout_file_reader.dart';

import '../../../core/database/quran_db_service.dart';
import '../../../core/database/quran_layout_package_validator.dart';

/// نوع الرمز المعروض في السطر المصحفي (إما كلمة قرآنية أو فاصلة نهاية آية)
enum QuranTokenType {
  word,
  ayahMarker,
}

/// توصيف رمز فردي معروض داخل السطر
class QuranDisplayToken {
  final QuranTokenType type;
  final int surahNumber;
  final int ayahNumber;
  final int? wordIndex;
  final String text;

  const QuranDisplayToken._({
    required this.type,
    required this.surahNumber,
    required this.ayahNumber,
    this.wordIndex,
    required this.text,
  });

  /// إنشاء رمز كلمة قرآنية
  factory QuranDisplayToken.word({
    required int surahNumber,
    required int ayahNumber,
    required int wordIndex,
    required String text,
  }) {
    return QuranDisplayToken._(
      type: QuranTokenType.word,
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      wordIndex: wordIndex,
      text: text,
    );
  }

  /// إنشاء رمز فاصلة نهاية الآية (الزهيرة)
  factory QuranDisplayToken.ayahMarker({
    required int surahNumber,
    required int ayahNumber,
    required String markerText,
  }) {
    return QuranDisplayToken._(
      type: QuranTokenType.ayahMarker,
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      text: markerText,
    );
  }

  bool get isWord => type == QuranTokenType.word;
  bool get isAyahMarker => type == QuranTokenType.ayahMarker;
}

/// نموذج السطر المصحفي الكامل بعد تجميعه من SQLite
class QuranLineLayout {
  final int lineNumber;
  final double yTop;
  final double yBottom;
  final double xStart;
  final double xEnd;
  final List<QuranDisplayToken> tokens;

  const QuranLineLayout({
    required this.lineNumber,
    required this.yTop,
    required this.yBottom,
    required this.xStart,
    required this.xEnd,
    required this.tokens,
  });

  double get height => (yBottom - yTop).abs();
  double get width => (xStart - xEnd).abs();
}

/// نوع العنصر المعروض داخل لوح الصفحة المصحفية
enum CanvasItemType {
  surahHeader,
  basmalah,
  verseLine,
}

/// عنصر لوح الصفحة المصحفية (إما ترويسة سورة أو بسملة مخطوطة أو سطر قرآني)
class QuranPageCanvasItem {
  final CanvasItemType type;
  final int surahNumber;
  final String? surahName;
  final String? basmalahGlyph;
  final QuranLineLayout? lineLayout;

  const QuranPageCanvasItem._({
    required this.type,
    required this.surahNumber,
    this.surahName,
    this.basmalahGlyph,
    this.lineLayout,
  });

  factory QuranPageCanvasItem.surahHeader({
    required int surahNumber,
    required String surahName,
  }) {
    return QuranPageCanvasItem._(
      type: CanvasItemType.surahHeader,
      surahNumber: surahNumber,
      surahName: surahName,
    );
  }

  factory QuranPageCanvasItem.basmalah({
    required int surahNumber,
    String glyph = '43', // البسملة المعتمدة رقم 43 من خط مجمع الملك فهد
  }) {
    return QuranPageCanvasItem._(
      type: CanvasItemType.basmalah,
      surahNumber: surahNumber,
      basmalahGlyph: glyph,
    );
  }

  factory QuranPageCanvasItem.verseLine({
    required int surahNumber,
    required QuranLineLayout lineLayout,
  }) {
    return QuranPageCanvasItem._(
      type: CanvasItemType.verseLine,
      surahNumber: surahNumber,
      lineLayout: lineLayout,
    );
  }

  bool get isHeader => type == CanvasItemType.surahHeader;
  bool get isBasmalah => type == CanvasItemType.basmalah;
  bool get isLine => type == CanvasItemType.verseLine;
}

/// نقطة بداية أو نهاية السطر في بيانات التخطيط
class QuranLineBoundary {
  final bool isAyahMarker;
  final int surahNumber;
  final int ayahNumber;
  final int wordIndex;

  const QuranLineBoundary({
    required this.isAyahMarker,
    required this.surahNumber,
    required this.ayahNumber,
    required this.wordIndex,
  });

  factory QuranLineBoundary.fromJson(Map<String, dynamic> json) {
    final type = json['type'];
    final surah = json['surah'];
    final ayah = json['ayah'];
    if (type is! String || surah is! int || ayah is! int) {
      throw const FormatException('Invalid Quran layout boundary.');
    }
    final isMarker = type == 'ayah_marker';
    final position = isMarker ? json['number'] : json['wordIndex'];
    if (position is! int || position < 1) {
      throw const FormatException('Invalid Quran layout word/marker position.');
    }
    return QuranLineBoundary(
      isAyahMarker: isMarker,
      surahNumber: surah,
      ayahNumber: ayah,
      wordIndex: position,
    );
  }
}

/// مواصفات السطر المستخرجة من ملف التخطيط JSON
class QuranRawLineSpec {
  final int lineNumber;
  final QuranLineBoundary start;
  final QuranLineBoundary end;
  final double yTop;
  final double yBottom;
  final double xStart;
  final double xEnd;

  const QuranRawLineSpec({
    required this.lineNumber,
    required this.start,
    required this.end,
    required this.yTop,
    required this.yBottom,
    required this.xStart,
    required this.xEnd,
  });

  factory QuranRawLineSpec.fromJson(Map<String, dynamic> json) {
    final rawStart = json['first_word'] ?? json['start'];
    final rawEnd = json['end_word'] ?? json['end'];
    final line = json['line'];
    if (line is! int || line < 1 ||
        rawStart is! Map<String, dynamic> ||
        rawEnd is! Map<String, dynamic>) {
      throw const FormatException('Invalid Quran layout line.');
    }

    return QuranRawLineSpec(
      lineNumber: line,
      start: QuranLineBoundary.fromJson(rawStart),
      end: QuranLineBoundary.fromJson(rawEnd),
      yTop: (json['y_top'] as num?)?.toDouble() ?? 0.0,
      yBottom: (json['y_bottom'] as num?)?.toDouble() ?? 34.0,
      xStart: (json['x_start'] as num?)?.toDouble() ?? 345.0,
      xEnd: (json['x_end'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class QuranLayoutDownloadResult {
  final int processedPages;
  final int availablePages;
  final List<int> failedPages;
  final bool cancelled;

  const QuranLayoutDownloadResult({
    required this.processedPages,
    required this.availablePages,
    required this.failedPages,
    required this.cancelled,
  });

  bool get isComplete => !cancelled && failedPages.isEmpty &&
      processedPages == QuranLayoutPackageValidator.totalPages;
}

enum QuranLayoutDownloadStatus { idle, downloading, paused, complete, failed }

@immutable
class QuranLayoutDownloadProgress {
  final QuranLayoutDownloadStatus status;
  final int processedPages;
  final int totalPages;
  final int availablePages;
  final List<int> failedPages;
  final String? error;

  const QuranLayoutDownloadProgress({
    this.status = QuranLayoutDownloadStatus.idle,
    this.processedPages = 0,
    this.totalPages = QuranLayoutPackageValidator.totalPages,
    this.availablePages = 0,
    this.failedPages = const [],
    this.error,
  });

  double get fraction => totalPages <= 0
      ? 0.0
      : (processedPages / totalPages).clamp(0.0, 1.0).toDouble();
}

/// خدمة إدارة وتجميع أسطر المصحف الشريف المستندة بالكامل إلى قاعدة بيانات SQLite
class QuranLayoutService {
  QuranLayoutService._();
  static final QuranLayoutService instance = QuranLayoutService._();

  // Cache only resolved directories; concurrent setup for the same version shares one Future.
  final QuranLayoutDirectoryCache _layoutDirectoryCache =
      QuranLayoutDirectoryCache(maxEntries: 8);

  // كاش LRU صغير لمواصفات الصفحات؛ لا نحتفظ بتخطيطات المصحف كلها في الذاكرة.
  // المفتاح: "riwayahSlug_databaseSha256_pageNum".
  final Map<String, List<QuranRawLineSpec>> _pageSpecsCache = {};
  static const int _maxPageSpecsCache = 24;

  // مشاركة Future واحد للصفحة نفسها لمنع تكرار قراءة الملف أو طلب الشبكة.
  final Map<String, Future<List<QuranRawLineSpec>>> _pageSpecsInFlight = {};
  final Map<String, String> _pageSpecsInFlightSources = {};
  final Map<String, String> _pageSpecsInFlightRequestIds = {};
  int _pageSpecsRequestSequence = 0;

  // Validated manifests and explicit full-download operations are scoped to
  // an exact text database and immutable layout-source commit.
  final Map<String, Map<String, dynamic>> _layoutManifestCache = {};
  final Map<String, http.Client> _layoutDownloadClients = {};
  final Map<String, Future<QuranLayoutDownloadResult>> _layoutDownloadOperations = {};
  final Set<String> _cancelledLayoutDownloads = {};
  final Map<String, ValueNotifier<QuranLayoutDownloadProgress>> _layoutProgress = {};

  // يسمح بإيقاف جدولة عمليات prefetch القديمة عند تغيّر الصفحة سريعاً.
  int _prefetchGeneration = 0;
  int _activePrefetchLoads = 0;
  static const int _maxConcurrentPrefetchLoads = 1;

  List<QuranRawLineSpec>? _getCachedPageSpecs(String key) {
    final cached = _pageSpecsCache.remove(key);
    if (cached != null) {
      _pageSpecsCache[key] = cached;
    }
    return cached;
  }

  void _cachePageSpecs(String key, List<QuranRawLineSpec> specs) {
    if (specs.isEmpty) return;

    _pageSpecsCache.remove(key);
    _pageSpecsCache[key] = specs;
    while (_pageSpecsCache.length > _maxPageSpecsCache) {
      _pageSpecsCache.remove(_pageSpecsCache.keys.first);
    }
  }

  // الروابط المباشرة لمستودع التخطيطات على GitHub لكل رواية
  static const String _layoutSourceCommit =
      'b46129ff162422fc162384755371dce7a8de91d1';
  static const String _githubBaseUrl =
      'https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/'
      '$_layoutSourceCommit/output';

  static String _normalizeRiwayahSlug(String riwayahId) {
    switch (riwayahId.toLowerCase()) {
      case 'hafs':
        return 'hafs';
      case 'warsh':
        return 'warsh';
      case 'douri':
        return 'douri';
      case 'qaloun':
      case 'qalun':
        return 'qalun';
      default:
        throw ArgumentError.value(riwayahId, 'riwayahId', 'Unsupported Quran riwayah.');
    }
  }

  /// تطهير وتجهيز اسم السورة ليعمل بتناغم تام مع محارف خط الديواني المركبة (Ligatures)
  static String formatSurahNameForDiwani(String rawName) {
    var clean = rawName;
    clean = clean.replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '');
    clean = clean.replaceAll(RegExp(r'[^\u0621-\u064A\s]'), '');
    clean = clean.trim();

    if (clean.startsWith('سورة')) {
      clean = clean.replaceFirst('سورة', '').trim();
    }

    return 'سورة $clean';
  }

  /// المجلد المحلي لتخزين ملفات تخطيط الصفحات لكل رواية بشكل دائم
  Future<Directory> _getLayoutDirectory(
    String riwayahSlug,
    String databaseSha256,
  ) {
    final generation = '$databaseSha256-${_layoutSourceCommit.substring(0, 12)}';
    final cacheKey = '$riwayahSlug|$generation';
    return _layoutDirectoryCache.get(
      cacheKey,
      create: () async {
        final appDir = await getApplicationDocumentsDirectory();
        final dir = Directory(
          p.join(appDir.path, 'mushaf_layouts', riwayahSlug, generation),
        );
        await dir.create(recursive: true);
        return dir;
      },
    );
  }

  Future<Map<String, dynamic>?> _loadLayoutManifest({
    required String riwayahSlug,
    required String databaseSha256,
    http.Client? client,
    int pageNumber = 0,
    String requestSource = 'maintenance',
  }) async {
    final cacheKey = '$riwayahSlug-$databaseSha256';
    final cached = _layoutManifestCache[cacheKey];
    if (cached != null) {
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'manifest_memory_cache',
        durationUs: 0,
        outcome: 'hit',
      );
      return cached;
    }
    _recordLayoutPhase(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'manifest_memory_cache',
      durationUs: 0,
      outcome: 'miss',
    );

    final directory = await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'manifest_directory',
      action: () => _getLayoutDirectory(riwayahSlug, databaseSha256),
    );
    final manifestFile = File(p.join(directory.path, 'manifest.json'));
    final manifestExists = await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'manifest_local_exists',
      action: manifestFile.exists,
    );
    if (manifestExists) {
      try {
        final manifestText = await _measureLayoutAsync(
          pageNumber: pageNumber,
          source: requestSource,
          phase: 'manifest_local_read',
          action: manifestFile.readAsString,
        );
        final validated = _measureLayoutSync(
          pageNumber: pageNumber,
          source: requestSource,
          phase: 'manifest_local_validation',
          action: () => QuranLayoutPackageValidator.validateManifest(
            manifestText,
            expectedRiwayahId: riwayahSlug,
            expectedDatabaseSha256: databaseSha256,
          ),
        );
        _layoutManifestCache[cacheKey] = validated;
        return validated;
      } catch (_) {
        _recordLayoutPhase(
          pageNumber: pageNumber,
          source: requestSource,
          phase: 'manifest_local_invalid',
          durationUs: 0,
          outcome: 'fallback_to_remote',
        );
      }
    }

    try {
      final uri = Uri.parse('$_githubBaseUrl/$riwayahSlug/manifest.json');
      final response = await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'manifest_remote_http',
        action: () => (client?.get(uri) ?? http.get(uri))
            .timeout(const Duration(seconds: 12)),
      );
      if (response.statusCode != 200) {
        _recordLayoutPhase(
          pageNumber: pageNumber,
          source: requestSource,
          phase: 'manifest_remote_status',
          durationUs: 0,
          outcome: response.statusCode.toString(),
        );
        return null;
      }
      final validated = _measureLayoutSync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'manifest_remote_validation',
        action: () => QuranLayoutPackageValidator.validateManifest(
          response.body,
          expectedRiwayahId: riwayahSlug,
          expectedDatabaseSha256: databaseSha256,
        ),
      );
      await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'manifest_atomic_write',
        action: () => _writeAtomically(
          manifestFile,
          response.body,
          pageNumber: pageNumber,
          requestSource: requestSource,
        ),
      );
      _layoutManifestCache[cacheKey] = validated;
      return validated;
    } catch (error) {
      debugPrint('Layout manifest unavailable for $riwayahSlug: $error');
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'manifest_remote_error',
        durationUs: 0,
        outcome: error.runtimeType.toString(),
      );
      return null;
    }
  }

  Future<void> _writeAtomically(
    File target,
    String content, {
    int pageNumber = 0,
    String requestSource = 'maintenance',
  }) async {
    await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'atomic_parent_directory_create',
      action: () => target.parent.create(recursive: true),
    );
    final temporary = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'atomic_temp_write_flush',
        action: () => temporary.writeAsString(content, flush: true),
      );
      final targetExists = await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'atomic_target_exists',
        action: target.exists,
      );
      if (targetExists) {
        await _measureLayoutAsync(
          pageNumber: pageNumber,
          source: requestSource,
          phase: 'atomic_target_delete',
          action: target.delete,
        );
      }
      await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'atomic_rename',
        action: () => temporary.rename(target.path),
      );
    } finally {
      await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'atomic_temp_cleanup',
        action: () async {
          try {
            await temporary.delete();
          } on FileSystemException {
            // The temporary file was already renamed or removed.
          }
        },
      );
    }
  }

  /// تنظيف وتجهيز نص الآية من أي أقواس تمهيداً لتقطيع كلماتها بدقة
  static List<String> extractAyahWords(String rawText) {
    final clean = rawText.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '').trim();
    if (clean.isEmpty) return [];
    return clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  }

  /// تحميل استباقي محدود للصفحات القريبة مع إلغاء جدولة الطلبات القديمة.
  /// لا نطلق أكثر من طلبَي prefetch في الوقت نفسه، ولا نجبر العرض على انتظارهما.
  void prefetchAdjacentPages({
    required int currentPage,
    required String riwayahId,
    int window = 2,
  }) {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final generation = ++_prefetchGeneration;
    unawaited(_runAdjacentPrefetch(
      currentPage: currentPage,
      riwayahId: slug,
      window: window.clamp(1, 2).toInt(),
      generation: generation,
    ));
  }

  Future<void> _runAdjacentPrefetch({
    required int currentPage,
    required String riwayahId,
    required int window,
    required int generation,
  }) async {
    for (int offset = 1; offset <= window; offset++) {
      if (generation != _prefetchGeneration) return;

      // نفضّل الصفحة الأقرب أولاً ثم الصفحة المقابلة لها.
      for (final page in [currentPage + offset, currentPage - offset]) {
        if (generation != _prefetchGeneration) return;
        if (page < 1 || page > 604) continue;

        if (_activePrefetchLoads >= _maxConcurrentPrefetchLoads) continue;

        _activePrefetchLoads++;
        unawaited(
          _loadPageSpecs(
            pageNumber: page,
            riwayahId: riwayahId,
            requestSource: 'prefetch',
          ).catchError((_) => <QuranRawLineSpec>[])
              .whenComplete(() => _activePrefetchLoads--),
        );

        // فسحة قصيرة بين الطلبات حتى لا تنشأ دفعة كبيرة أثناء التقليب.
        await Future.delayed(const Duration(milliseconds: 35));
      }
    }
  }

  /// Count only local pages that satisfy the versioned layout contract.
  Future<int> getDownloadedLayoutsCount(String riwayahId) async {
    final slug = _normalizeRiwayahSlug(riwayahId);
    try {
      final activeSlug =
          _normalizeRiwayahSlug(QuranDbService.instance.activeRiwayah.id);
      if (slug != activeSlug) return 0;
      final databaseHash =
          await QuranDbService.instance.getActiveDatabaseSha256();
      final manifest = await _loadLayoutManifest(
        riwayahSlug: slug,
        databaseSha256: databaseHash,
      );
      if (manifest == null) return 0;
      final directory = await _getLayoutDirectory(slug, databaseHash);
      var count = 0;
      for (var page = 1; page <= QuranLayoutPackageValidator.totalPages; page++) {
        final file = File(p.join(
          directory.path,
          'page_${page.toString().padLeft(3, '0')}.json',
        ));
        if (!await file.exists()) continue;
        try {
          final specs = _parsePageJson(
            await file.readAsString(),
            pageNumber: page,
          );
          final pageAyahs =
              await QuranDbService.instance.getAyahsByPage(page);
          _validateSpecsAgainstPageAyahs(specs, pageAyahs);
          count++;
        } catch (_) {}
      }
      return count;
    } catch (_) {
      return 0;
    }
  }

  ValueListenable<QuranLayoutDownloadProgress> progressFor(String riwayahId) {
    final slug = _normalizeRiwayahSlug(riwayahId);
    return _layoutProgress.putIfAbsent(
      slug,
      () => ValueNotifier(const QuranLayoutDownloadProgress()),
    );
  }

  void _publishLayoutProgress(
    String riwayahId,
    QuranLayoutDownloadProgress progress,
  ) {
    final notifier = progressFor(riwayahId);
    if (notifier is ValueNotifier<QuranLayoutDownloadProgress>) {
      notifier.value = progress;
    }
  }

  bool isDownloading(String riwayahId) =>
      _layoutDownloadClients.containsKey(_normalizeRiwayahSlug(riwayahId));

  /// Pauses background transfer. Each completed, validated page remains on disk.
  bool pauseRiwayahLayoutsDownload(String riwayahId) {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final client = _layoutDownloadClients[slug];
    if (client == null) return false;
    _cancelledLayoutDownloads.add(slug);
    final current = progressFor(slug).value;
    _publishLayoutProgress(
      slug,
      QuranLayoutDownloadProgress(
        status: QuranLayoutDownloadStatus.paused,
        processedPages: current.processedPages,
        totalPages: current.totalPages,
        availablePages: current.availablePages,
        failedPages: current.failedPages,
      ),
    );
    client.close();
    return true;
  }

  /// Legacy API now means pause; validated page files are never deleted.
  bool cancelRiwayahLayoutsDownload(String riwayahId) =>
      pauseRiwayahLayoutsDownload(riwayahId);

  Future<QuranLayoutDownloadResult> resumeRiwayahLayoutsDownload(
    String riwayahId, {
    int? priorityPage,
  }) async {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final pending = _layoutDownloadOperations[slug];
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    return downloadAllRiwayahLayouts(
      slug,
      priorityPage: priorityPage,
    );
  }

  /// A horizontal switch promotes its visible page ahead of the remaining pack.
  /// If a background batch is active it is paused first; validated pages survive.
  Future<void> prioritizePageForHorizontal({
    required String riwayahId,
    required int pageNumber,
  }) async {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final pending = _layoutDownloadOperations[slug];
    if (pending != null) {
      pauseRiwayahLayoutsDownload(slug);
      try {
        await pending;
      } catch (_) {}
    }
    unawaited(
      downloadAllRiwayahLayouts(
        slug,
        priorityPage: pageNumber,
      ).catchError((error) {
        debugPrint('Unable to resume the $slug layout pack: $error');
        return const QuranLayoutDownloadResult(
          processedPages: 0,
          availablePages: 0,
          failedPages: [],
          cancelled: false,
        );
      }),
    );
  }

  /// Downloads the active riwayah's full layout pack in the background.
  /// Repeated requests for the same edition join the existing operation.
  /// Page navigation fetches only the needed page and nearby prefetch window.
  Future<QuranLayoutDownloadResult> downloadAllRiwayahLayouts(
    String riwayahId, {
    void Function(int processed, int total)? onProgress,
    int? priorityPage,
  }) {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final existing = _layoutDownloadOperations[slug];
    if (existing != null) return existing;

    final operation = _downloadAllRiwayahLayouts(
      slug,
      onProgress: onProgress,
      priorityPage: priorityPage,
    );
    late final Future<QuranLayoutDownloadResult> trackedOperation;
    trackedOperation = operation.whenComplete(() {
      if (identical(_layoutDownloadOperations[slug], trackedOperation)) {
        _layoutDownloadOperations.remove(slug);
      }
    });
    _layoutDownloadOperations[slug] = trackedOperation;
    return trackedOperation;
  }

  Future<QuranLayoutDownloadResult> _downloadAllRiwayahLayouts(
    String slug, {
    void Function(int processed, int total)? onProgress,
    int? priorityPage,
  }) async {
    final activeSlug =
        _normalizeRiwayahSlug(QuranDbService.instance.activeRiwayah.id);
    if (slug != activeSlug) {
      throw StateError('Cannot download layouts for an inactive riwayah.');
    }
    if (_layoutDownloadClients.containsKey(slug)) {
      throw StateError('A layout download is already running for $slug.');
    }
    final client = http.Client();
    _layoutDownloadClients[slug] = client;
    _cancelledLayoutDownloads.remove(slug);
    var available = 0;
    var processed = 0;
    final failedPages = <int>[];
    _publishLayoutProgress(
      slug,
      const QuranLayoutDownloadProgress(
        status: QuranLayoutDownloadStatus.downloading,
      ),
    );

    try {
      final databaseHash =
          await QuranDbService.instance.getActiveDatabaseSha256();
      final manifest = await _loadLayoutManifest(
        riwayahSlug: slug,
        databaseSha256: databaseHash,
        client: client,
      );
      if (_cancelledLayoutDownloads.contains(slug)) {
        _publishLayoutProgress(
          slug,
          const QuranLayoutDownloadProgress(
            status: QuranLayoutDownloadStatus.paused,
          ),
        );
        return const QuranLayoutDownloadResult(
          processedPages: 0,
          availablePages: 0,
          failedPages: [],
          cancelled: true,
        );
      }
      if (manifest == null) {
        throw StateError(
          'No compatible layout manifest is available for $slug and the active Quran database.',
        );
      }

      final totalPages = manifest['total_pages'] as int;
      const batchSize = 3;
      final pageOrder = <int>[];
      if (priorityPage != null && priorityPage >= 1 && priorityPage <= totalPages) {
        pageOrder.add(priorityPage);
      }
      pageOrder.addAll(
        List<int>.generate(totalPages, (index) => index + 1)
            .where((page) => !pageOrder.contains(page)),
      );

      for (var offset = 0; offset < pageOrder.length; offset += batchSize) {
        if (_cancelledLayoutDownloads.contains(slug)) break;
        final pages = pageOrder.skip(offset).take(batchSize).toList();
        final results = await Future.wait(pages.map((page) async {
          try {
            final specs = await _loadPageSpecs(
              pageNumber: page,
              riwayahId: slug,
              client: client,
              requestSource: 'download',
            );
            return (page: page, available: specs.isNotEmpty);
          } catch (error) {
            debugPrint('Offline layout download failed for $slug page $page: $error');
            return (page: page, available: false);
          }
        }));
        for (final result in results) {
          if (_cancelledLayoutDownloads.contains(slug) && !result.available) {
            // A request interrupted by pause is not a completed/failed page.
            continue;
          }
          if (result.available) {
            available++;
          } else {
            failedPages.add(result.page);
          }
          processed++;
        }
        onProgress?.call(processed, totalPages);
        _publishLayoutProgress(
          slug,
          QuranLayoutDownloadProgress(
            status: QuranLayoutDownloadStatus.downloading,
            processedPages: processed,
            totalPages: totalPages,
            availablePages: available,
            failedPages: List<int>.unmodifiable(failedPages),
          ),
        );
      }
      final wasPaused = _cancelledLayoutDownloads.contains(slug);
      final result = QuranLayoutDownloadResult(
        processedPages: processed,
        availablePages: available,
        failedPages: List<int>.unmodifiable(failedPages),
        cancelled: wasPaused,
      );
      _publishLayoutProgress(
        slug,
        QuranLayoutDownloadProgress(
          status: wasPaused
              ? QuranLayoutDownloadStatus.paused
              : result.isComplete
                  ? QuranLayoutDownloadStatus.complete
                  : QuranLayoutDownloadStatus.failed,
          processedPages: processed,
          totalPages: totalPages,
          availablePages: available,
          failedPages: List<int>.unmodifiable(failedPages),
        ),
      );
      return result;
    } catch (error) {
      final current = progressFor(slug).value;
      _publishLayoutProgress(
        slug,
        QuranLayoutDownloadProgress(
          status: _cancelledLayoutDownloads.contains(slug)
              ? QuranLayoutDownloadStatus.paused
              : QuranLayoutDownloadStatus.failed,
          processedPages: current.processedPages,
          totalPages: current.totalPages,
          availablePages: current.availablePages,
          failedPages: current.failedPages,
          error: _cancelledLayoutDownloads.contains(slug) ? null : error.toString(),
        ),
      );
      rethrow;
    } finally {
      _layoutDownloadClients.remove(slug);
      client.close();
      _cancelledLayoutDownloads.remove(slug);
    }
  }

  // Cancellation is intentionally retained as a pause-only compatibility alias.


  void _recordLayoutPhase({
    required int pageNumber,
    required String source,
    required String phase,
    required int durationUs,
    int? startElapsedUs,
    String measurement = 'wall_or_sync_elapsed',
    String? outcome,
    Map<String, Object?> details = const {},
  }) {
    QuranHorizontalBenchmark.instance.recordLayoutPhase(
      page: pageNumber,
      source: source,
      phase: phase,
      durationUs: durationUs,
      startElapsedUs: startElapsedUs,
      measurement: measurement,
      outcome: outcome,
      details: details,
    );
  }

  Future<T> _measureLayoutAsync<T>({
    required int pageNumber,
    required String source,
    required String phase,
    required Future<T> Function() action,
  }) async {
    if (!QuranHorizontalBenchmark.instance.isRecording) return action();
    final stopwatch = Stopwatch()..start();
    final startElapsedUs = QuranHorizontalBenchmark.instance.elapsedMicroseconds;
    var outcome = 'success';
    try {
      return await action();
    } catch (error) {
      outcome = 'error:${error.runtimeType}';
      rethrow;
    } finally {
      stopwatch.stop();
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: source,
        phase: phase,
        durationUs: stopwatch.elapsedMicroseconds,
        startElapsedUs: startElapsedUs,
        measurement: 'async_wall_wait',
        outcome: outcome,
      );
    }
  }

  T _measureLayoutSync<T>({
    required int pageNumber,
    required String source,
    required String phase,
    required T Function() action,
  }) {
    if (!QuranHorizontalBenchmark.instance.isRecording) return action();
    final stopwatch = Stopwatch()..start();
    final startElapsedUs = QuranHorizontalBenchmark.instance.elapsedMicroseconds;
    var outcome = 'success';
    try {
      return action();
    } catch (error) {
      outcome = 'error:${error.runtimeType}';
      rethrow;
    } finally {
      stopwatch.stop();
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: source,
        phase: phase,
        durationUs: stopwatch.elapsedMicroseconds,
        startElapsedUs: startElapsedUs,
        measurement: 'sync_ui_isolate_elapsed',
        outcome: outcome,
      );
    }
  }

  /// جلب مواصفات السطور مع مشاركة الطلبات الجارية وتخزين محدود للذاكرة.
  Future<List<QuranRawLineSpec>> _loadPageSpecs({
    required int pageNumber,
    required String riwayahId,
    http.Client? client,
    String requestSource = 'foreground',
  }) {
    final benchmark = QuranHorizontalBenchmark.instance;
    if (!benchmark.isRecording) {
      return _loadPageSpecsInternal(
        pageNumber: pageNumber,
        riwayahId: riwayahId,
        client: client,
        requestSource: requestSource,
      );
    }
    return benchmark.traceOperation(
      name: 'layout_page_request',
      page: pageNumber,
      source: requestSource,
      details: {'riwayah': _normalizeRiwayahSlug(riwayahId)},
      action: () => _loadPageSpecsInternal(
        pageNumber: pageNumber,
        riwayahId: riwayahId,
        client: client,
        requestSource: requestSource,
      ),
    );
  }

  Future<List<QuranRawLineSpec>> _loadPageSpecsInternal({
    required int pageNumber,
    required String riwayahId,
    http.Client? client,
    String requestSource = 'foreground',
  }) async {
    if (pageNumber < 1 || pageNumber > 604) {
      return const <QuranRawLineSpec>[];
    }

    final slug = _normalizeRiwayahSlug(riwayahId);
    final activeSlug =
        _normalizeRiwayahSlug(QuranDbService.instance.activeRiwayah.id);
    if (slug != activeSlug) {
      throw StateError('Requested layout riwayah does not match the active Quran database.');
    }
    final databaseHash = await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'active_database_hash',
      action: QuranDbService.instance.getActiveDatabaseSha256,
    );
    final cacheKey = '${slug}_${databaseHash}_$pageNumber';

    final cached = _getCachedPageSpecs(cacheKey);
    _recordLayoutPhase(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'page_specs_memory_cache',
      durationUs: 0,
      outcome: cached == null ? 'miss' : 'hit',
    );
    if (cached != null) return cached;

    final pending = _pageSpecsInFlight[cacheKey];
    if (pending != null) {
      final waiterRequestId = 'layout-waiter-${++_pageSpecsRequestSequence}';
      final waitStopwatch = Stopwatch()..start();
      final waitStartElapsedUs = QuranHorizontalBenchmark.instance.elapsedMicroseconds;
      final pendingSource = _pageSpecsInFlightSources[cacheKey] ?? 'unknown';
      final ownerRequestId = _pageSpecsInFlightRequestIds[cacheKey];
      final promotePrefetch =
          requestSource == 'foreground' && pendingSource == 'prefetch';
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'page_specs_in_flight',
        durationUs: 0,
        outcome: promotePrefetch ? 'foreground_promoted_prefetch' : 'joined',
      );
      if (!promotePrefetch) {
        try {
          return await pending;
        } finally {
          waitStopwatch.stop();
          _recordLayoutPhase(
            pageNumber: pageNumber,
            source: requestSource,
            phase: 'in_flight_wait',
            durationUs: waitStopwatch.elapsedMicroseconds,
            startElapsedUs: waitStartElapsedUs,
            measurement: 'async_wait_for_shared_request',
            outcome: 'joined_$pendingSource',
          );
          QuranHorizontalBenchmark.instance.recordSharedLayoutRequestWait(
            page: pageNumber,
            source: requestSource,
            ownerSource: pendingSource,
            ownerRequestId: ownerRequestId,
            waiterRequestId: waiterRequestId,
            durationUs: waitStopwatch.elapsedMicroseconds,
            startElapsedUs: waitStartElapsedUs,
            outcome: 'joined_$pendingSource',
          );
        }
      }

      // Let an already-running local prefetch finish. If it did not produce a
      // validated local page, retry as foreground so the visible page owns the
      // remote request instead of waiting behind background work.
      List<QuranRawLineSpec>? prefetchedSpecs;
      try {
        prefetchedSpecs = await pending;
      } catch (_) {
        // A prefetch failure must not prevent the visible page from loading.
      }
      waitStopwatch.stop();
      final waitOutcome = prefetchedSpecs != null && prefetchedSpecs.isNotEmpty
          ? 'prefetch_satisfied_foreground'
          : 'prefetch_empty_retry_foreground';
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'in_flight_wait',
        durationUs: waitStopwatch.elapsedMicroseconds,
        startElapsedUs: waitStartElapsedUs,
        measurement: 'async_wait_for_shared_request',
        outcome: waitOutcome,
      );
      QuranHorizontalBenchmark.instance.recordSharedLayoutRequestWait(
        page: pageNumber,
        source: requestSource,
        ownerSource: pendingSource,
        ownerRequestId: ownerRequestId,
        waiterRequestId: waiterRequestId,
        durationUs: waitStopwatch.elapsedMicroseconds,
        startElapsedUs: waitStartElapsedUs,
        outcome: waitOutcome,
      );
      if (prefetchedSpecs != null && prefetchedSpecs.isNotEmpty) {
        return prefetchedSpecs;
      }
      return _loadPageSpecs(
        pageNumber: pageNumber,
        riwayahId: riwayahId,
        client: client,
        requestSource: requestSource,
      );
    }

    final requestId = 'layout-request-${++_pageSpecsRequestSequence}';
    final future = _loadPageSpecsUncached(
      pageNumber: pageNumber,
      requestId: requestId,
      riwayahSlug: slug,
      databaseSha256: databaseHash,
      cacheKey: cacheKey,
      client: client,
      requestSource: requestSource,
    );
    _pageSpecsInFlight[cacheKey] = future;
    _pageSpecsInFlightSources[cacheKey] = requestSource;
    _pageSpecsInFlightRequestIds[cacheKey] = requestId;

    try {
      return await future;
    } finally {
      if (identical(_pageSpecsInFlight[cacheKey], future)) {
        _pageSpecsInFlight.remove(cacheKey);
        _pageSpecsInFlightSources.remove(cacheKey);
        _pageSpecsInFlightRequestIds.remove(cacheKey);
      }
    }
  }

  Future<List<QuranRawLineSpec>> _loadPageSpecsUncached({
    required int pageNumber,
    required String requestId,
    required String riwayahSlug,
    required String databaseSha256,
    required String cacheKey,
    http.Client? client,
    required String requestSource,
  }) async {
    final manifest = await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'manifest_load',
      action: () => _loadLayoutManifest(
        riwayahSlug: riwayahSlug,
        databaseSha256: databaseSha256,
        client: client,
        pageNumber: pageNumber,
        requestSource: requestSource,
      ),
    );
    if (manifest == null || pageNumber > (manifest['total_pages'] as int)) {
      return const <QuranRawLineSpec>[];
    }

    final paddedPage = pageNumber.toString().padLeft(3, '0');
    final fileName = 'page_$paddedPage.json';
    final layoutDir = await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'local_layout_directory',
      action: () => _getLayoutDirectory(riwayahSlug, databaseSha256),
    );
    final localFile = File(p.join(layoutDir.path, fileName));

    // Read directly instead of stat-then-read. On Android, the extra exists()
    // syscall can be disproportionately expensive under filesystem contention.
    // A missing file is represented by null; malformed files are removed below.
    final localJson = await _measureLayoutAsync(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'local_file_read',
      action: () => QuranLayoutFileReader.readIfPresent(
        localFile,
        pageNumber: pageNumber,
        source: requestSource,
        requestId: requestId,
      ),
    );
    _recordLayoutPhase(
      pageNumber: pageNumber,
      source: requestSource,
      phase: 'local_file_read_result',
      durationUs: 0,
      outcome: localJson == null ? 'miss' : 'hit',
      details: {
        if (localJson != null) 'character_count': localJson.length,
      },
    );
    if (localJson != null) {
      try {
        final specs = _parsePageJson(
          localJson,
          pageNumber: pageNumber,
          source: '${requestSource}_local',
        );
        if (specs.isNotEmpty) {
          final pageAyahs = await _measureLayoutAsync(
            pageNumber: pageNumber,
            source: requestSource,
            phase: 'local_page_ayahs_lookup',
            action: () => QuranDbService.instance.getAyahsByPage(pageNumber),
          );
          _measureLayoutSync(
            pageNumber: pageNumber,
            source: requestSource,
            phase: 'local_specs_validation',
            action: () => _validateSpecsAgainstPageAyahs(specs, pageAyahs),
          );
          _cachePageSpecs(cacheKey, specs);
          return specs;
        }
      } catch (error) {
        // delete() is attempted directly; do not perform another exists() stat.
        try {
          await localFile.delete();
        } on FileSystemException {
          // The file may have disappeared during concurrent maintenance.
        }
        debugPrint('Ignoring invalid cached layout $riwayahSlug/$fileName: $error');
      }
    }

    // Prefetch is strictly local-only. It must not start a network request
    // that a newly visible page would then have to wait behind.
    if (requestSource == 'prefetch') {
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'prefetch_remote_skipped',
        durationUs: 0,
        outcome: 'local_cache_miss',
      );
      return const <QuranRawLineSpec>[];
    }

    try {
      final url = Uri.parse('$_githubBaseUrl/$riwayahSlug/pages/$fileName');
      final response = await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'remote_http',
        action: () => (client?.get(url) ?? http.get(url))
            .timeout(const Duration(seconds: 12)),
      );
      _recordLayoutPhase(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'remote_http_response',
        durationUs: 0,
        outcome: response.statusCode.toString(),
        details: {'body_character_count': response.body.length},
      );
      if (response.statusCode != 200) {
        _recordLayoutPhase(
          pageNumber: pageNumber,
          source: requestSource,
          phase: 'remote_http_status',
          durationUs: 0,
          outcome: response.statusCode.toString(),
        );
        return const <QuranRawLineSpec>[];
      }
      final specs = _parsePageJson(
        response.body,
        pageNumber: pageNumber,
        source: '${requestSource}_remote',
      );
      if (specs.isEmpty) return const <QuranRawLineSpec>[];
      final pageAyahs = await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'remote_page_ayahs_lookup',
        action: () => QuranDbService.instance.getAyahsByPage(pageNumber),
      );
      _measureLayoutSync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'remote_specs_validation',
        action: () => _validateSpecsAgainstPageAyahs(specs, pageAyahs),
      );
      await _measureLayoutAsync(
        pageNumber: pageNumber,
        source: requestSource,
        phase: 'atomic_local_write',
        action: () => _writeAtomically(
        localFile,
        response.body,
        pageNumber: pageNumber,
        requestSource: requestSource,
      ),
      );
      _cachePageSpecs(cacheKey, specs);
      return specs;
    } catch (error) {
      debugPrint('Layout fetch rejected for $riwayahSlug page $pageNumber: $error');
      return const <QuranRawLineSpec>[];
    }
  }

  List<QuranRawLineSpec> _parsePageJson(
    String jsonString, {
    required int pageNumber,
    String source = 'maintenance',
  }) {
    final decoded = _measureLayoutSync(
      pageNumber: pageNumber,
      source: source,
      phase: 'json_validate',
      action: () => QuranLayoutPackageValidator.validatePage(
        jsonString,
        expectedPage: pageNumber,
      ),
    );
    final lines = decoded['lines'] as List<dynamic>;
    return _measureLayoutSync(
      pageNumber: pageNumber,
      source: source,
      phase: 'spec_materialization',
      action: () => List<QuranRawLineSpec>.unmodifiable(
        lines.map((line) => QuranRawLineSpec.fromJson(
          line as Map<String, dynamic>,
        )),
      ),
    );
  }

  /// تجميع وتوليد أسطر الصفحة المصحفية بالربط المحكم بين مواصفات التخطيط وآيات SQLite
  Future<List<QuranLineLayout>> getPageLines({
    required int pageNumber,
    required List<AyahItem> pageAyahs,
    required String riwayahId,
  }) async {
    if (pageAyahs.isEmpty) return [];

    if (pageNumber < 1 || pageNumber > QuranLayoutPackageValidator.totalPages ||
        pageAyahs.any((ayah) => ayah.pageNumber != pageNumber)) {
      throw const FormatException('Quran page coordinates do not match the requested layout page.');
    }
    final specs = await _loadPageSpecs(
      pageNumber: pageNumber,
      riwayahId: riwayahId,
      requestSource: 'foreground',
    );

    if (specs.isEmpty) return [];
    _measureLayoutSync(
      pageNumber: pageNumber,
      source: 'foreground',
      phase: 'specs_against_ayahs_validation',
      action: () => _validateSpecsAgainstPageAyahs(specs, pageAyahs),
    );

    final wordsBySurahAndAyah = _measureLayoutSync(
      pageNumber: pageNumber,
      source: 'foreground',
      phase: 'ayah_word_index_build',
      action: () {
        final map = <String, List<String>>{};
        for (final ayah in pageAyahs) {
          final key = '${ayah.surahNumber}_${ayah.ayahNumber}';
          map[key] = extractAyahWords(ayah.text);
        }
        return map;
      },
    );

    final lines = _measureLayoutSync(
      pageNumber: pageNumber,
      source: 'foreground',
      phase: 'line_token_materialization',
      action: () {
        final result = <QuranLineLayout>[];
        for (final spec in specs) {
      final List<QuranDisplayToken> tokens = [];

      int currentSurah = spec.start.surahNumber;
      int currentAyah = spec.start.ayahNumber;
      int currentWordIdx = spec.start.wordIndex;

      final targetEndSurah = spec.end.surahNumber;
      final targetEndAyah = spec.end.ayahNumber;
      final targetEndWordIdx = spec.end.wordIndex;
      final isEndMarker = spec.end.isAyahMarker;

      bool lineCompleted = false;

      while (!lineCompleted) {
        final ayahKey = '${currentSurah}_$currentAyah';
        final ayahWords = wordsBySurahAndAyah[ayahKey] ?? [];
        final totalWordsInAyah = ayahWords.length;

        if (currentWordIdx <= totalWordsInAyah && currentWordIdx > 0) {
          final wordText = ayahWords[currentWordIdx - 1];
          tokens.add(
            QuranDisplayToken.word(
              surahNumber: currentSurah,
              ayahNumber: currentAyah,
              wordIndex: currentWordIdx,
              text: wordText,
            ),
          );

          if (!isEndMarker &&
              currentSurah == targetEndSurah &&
              currentAyah == targetEndAyah &&
              currentWordIdx == targetEndWordIdx) {
            lineCompleted = true;
            break;
          }

          if (currentWordIdx == totalWordsInAyah) {
            tokens.add(
              QuranDisplayToken.ayahMarker(
                surahNumber: currentSurah,
                ayahNumber: currentAyah,
                markerText: currentAyah.toString(),
              ),
            );

            if (isEndMarker &&
                currentSurah == targetEndSurah &&
                currentAyah == targetEndAyah) {
              lineCompleted = true;
              break;
            }

            final nextAyahKey = '${currentSurah}_${currentAyah + 1}';
            if (wordsBySurahAndAyah.containsKey(nextAyahKey)) {
              currentAyah++;
              currentWordIdx = 1;
            } else {
              final nextSurahNumber = currentSurah + 1;
              final firstAyahNextSurahKey = '${nextSurahNumber}_1';
              if (wordsBySurahAndAyah.containsKey(firstAyahNextSurahKey)) {
                currentSurah = nextSurahNumber;
                currentAyah = 1;
                currentWordIdx = 1;
              } else {
                lineCompleted = true;
                break;
              }
            }
            continue;
          }

          currentWordIdx++;
        } else {
          break;
        }
      }

      if (!lineCompleted || tokens.isEmpty) {
        throw const FormatException(
          'Layout line could not be resolved completely against the active Quran text.',
        );
      }

          result.add(
            QuranLineLayout(
              lineNumber: spec.lineNumber,
              yTop: spec.yTop,
              yBottom: spec.yBottom,
              xStart: spec.xStart,
              xEnd: spec.xEnd,
              tokens: tokens,
            ),
          );
        }
        return result;
      },
    );

    QuranHorizontalBenchmark.instance.recordTraceSpan(
      name: 'line_token_counts',
      page: pageNumber,
      source: 'foreground',
      durationUs: 0,
      measurement: 'count',
      details: {
        'line_count': lines.length,
        'token_count': lines.fold<int>(0, (sum, line) => sum + line.tokens.length),
        'ayah_count': pageAyahs.length,
        'layout_spec_count': specs.length,
      },
    );
    return lines;
  }

  void _validateSpecsAgainstPageAyahs(
    List<QuranRawLineSpec> specs,
    List<AyahItem> pageAyahs,
  ) {
    final wordCounts = <String, int>{};
    for (final ayah in pageAyahs) {
      final key = '${ayah.surahNumber}_${ayah.ayahNumber}';
      if (wordCounts.containsKey(key)) {
        throw const FormatException('Duplicate ayah coordinates in layout page data.');
      }
      wordCounts[key] = extractAyahWords(ayah.text).length;
    }

    for (final spec in specs) {
      for (final boundary in [spec.start, spec.end]) {
        final key = '${boundary.surahNumber}_${boundary.ayahNumber}';
        final wordCount = wordCounts[key];
        if (wordCount == null ||
            (!boundary.isAyahMarker && boundary.wordIndex > wordCount)) {
          throw const FormatException(
            'Layout boundary is outside the active Quran page text.',
          );
        }
      }
    }
  }

  /// المحرك الرئيسي لتحويل الصفحة المصحفية إلى مجرى عناصر متكامل (Canvas Flow Stream)
  Future<List<QuranPageCanvasItem>> getPageCanvasItems({
    required int pageNumber,
    required List<AyahItem> pageAyahs,
    required String riwayahId,
    required Map<int, String> surahNamesMap,
  }) async {
    final lines = await getPageLines(
      pageNumber: pageNumber,
      pageAyahs: pageAyahs,
      riwayahId: riwayahId,
    );

    if (lines.isEmpty) return [];

    final items = _measureLayoutSync(
      pageNumber: pageNumber,
      source: 'foreground',
      phase: 'canvas_item_assembly',
      action: () {
        final result = <QuranPageCanvasItem>[];
        final introducedSurahs = <int>{};
        final isHafs = riwayahId.toLowerCase() == 'hafs';

        for (final line in lines) {
      if (line.tokens.isEmpty) continue;

      final firstToken = line.tokens.first;
      final tokenSurah = firstToken.surahNumber;
      final tokenAyah = firstToken.ayahNumber;

      // فحص بداية سورة جديدة في هذا السطر
      if (!introducedSurahs.contains(tokenSurah) && tokenAyah == 1) {
        introducedSurahs.add(tokenSurah);

        final rawName = surahNamesMap[tokenSurah] ?? 'سورة';
        final diwaniFormattedName = formatSurahNameForDiwani(rawName);

        // 1. ترويسة السورة
        result.add(QuranPageCanvasItem.surahHeader(
          surahNumber: tokenSurah,
          surahName: diwaniFormattedName,
        ));

        // 2. فحص وضبط البسملة التراثية رقم 43
        final bool skipBasmalahForFatihahInHafs = (tokenSurah == 1 && isHafs);
        final bool skipBasmalahForTawbah = (tokenSurah == 9);

        if (!skipBasmalahForFatihahInHafs && !skipBasmalahForTawbah) {
          result.add(QuranPageCanvasItem.basmalah(
            surahNumber: tokenSurah,
            glyph: '43',
          ));
        }
      }

          // 3. السطر القرآني
          result.add(QuranPageCanvasItem.verseLine(
            surahNumber: tokenSurah,
            lineLayout: line,
          ));
        }
        return result;
      },
    );

    QuranHorizontalBenchmark.instance.recordTraceSpan(
      name: 'canvas_item_counts',
      page: pageNumber,
      source: 'foreground',
      durationUs: 0,
      measurement: 'count',
      details: {
        'canvas_item_count': items.length,
        'line_count': lines.length,
      },
    );
    return items;
  }
}
