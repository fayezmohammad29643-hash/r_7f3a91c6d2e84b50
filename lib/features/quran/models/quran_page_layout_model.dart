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
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

/// خدمة إدارة وتجميع أسطر المصحف الشريف المستندة بالكامل إلى قاعدة بيانات SQLite
class QuranLayoutService {
  QuranLayoutService._();
  static final QuranLayoutService instance = QuranLayoutService._();

  // كاش LRU صغير لمواصفات الصفحات؛ لا نحتفظ بتخطيطات المصحف كلها في الذاكرة.
  // المفتاح: "riwayahSlug_databaseSha256_pageNum".
  final Map<String, List<QuranRawLineSpec>> _pageSpecsCache = {};
  static const int _maxPageSpecsCache = 24;

  // مشاركة Future واحد للصفحة نفسها لمنع تكرار قراءة الملف أو طلب الشبكة.
  final Map<String, Future<List<QuranRawLineSpec>>> _pageSpecsInFlight = {};

  // Validated manifests and explicit full-download operations are scoped to
  // an exact text database and immutable layout-source commit.
  final Map<String, Map<String, dynamic>> _layoutManifestCache = {};
  final Map<String, http.Client> _layoutDownloadClients = {};
  final Map<String, Future<QuranLayoutDownloadResult>> _layoutDownloadOperations = {};
  final Set<String> _cancelledLayoutDownloads = {};

  // يسمح بإيقاف جدولة عمليات prefetch القديمة عند تغيّر الصفحة سريعاً.
  int _prefetchGeneration = 0;
  int _activePrefetchLoads = 0;
  static const int _maxConcurrentPrefetchLoads = 2;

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
  ) async {
    final appDir = await getApplicationDocumentsDirectory();
    final generation = '$databaseSha256-${_layoutSourceCommit.substring(0, 12)}';
    final dir = Directory(
      p.join(appDir.path, 'mushaf_layouts', riwayahSlug, generation),
    );
    await dir.create(recursive: true);
    return dir;
  }

  Future<Map<String, dynamic>?> _loadLayoutManifest({
    required String riwayahSlug,
    required String databaseSha256,
    http.Client? client,
  }) async {
    final cacheKey = '$riwayahSlug-$databaseSha256';
    final cached = _layoutManifestCache[cacheKey];
    if (cached != null) return cached;

    final directory = await _getLayoutDirectory(riwayahSlug, databaseSha256);
    final manifestFile = File(p.join(directory.path, 'manifest.json'));
    if (await manifestFile.exists()) {
      try {
        final validated = QuranLayoutPackageValidator.validateManifest(
          await manifestFile.readAsString(),
          expectedRiwayahId: riwayahSlug,
          expectedDatabaseSha256: databaseSha256,
        );
        _layoutManifestCache[cacheKey] = validated;
        return validated;
      } catch (_) {
        // An invalid local manifest is never used as an offline fallback.
      }
    }

    try {
      final uri = Uri.parse('$_githubBaseUrl/$riwayahSlug/manifest.json');
      final response = await (client?.get(uri) ?? http.get(uri))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return null;
      final validated = QuranLayoutPackageValidator.validateManifest(
        response.body,
        expectedRiwayahId: riwayahSlug,
        expectedDatabaseSha256: databaseSha256,
      );
      await _writeAtomically(manifestFile, response.body);
      _layoutManifestCache[cacheKey] = validated;
      return validated;
    } catch (error) {
      debugPrint('Layout manifest unavailable for $riwayahSlug: $error');
      return null;
    }
  }

  Future<void> _writeAtomically(File target, String content) async {
    await target.parent.create(recursive: true);
    final temporary = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsString(content, flush: true);
      if (await target.exists()) await target.delete();
      await temporary.rename(target.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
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
          _loadPageSpecs(pageNumber: page, riwayahId: riwayahId)
              .catchError((_) => <QuranRawLineSpec>[])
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

  /// Downloads the active riwayah's full layout pack after a riwayah switch.
  /// Repeated requests for the same edition join the existing operation.
  /// Page navigation itself only fetches the needed page and nearby prefetch window.
  Future<QuranLayoutDownloadResult> downloadAllRiwayahLayouts(
    String riwayahId, {
    void Function(int processed, int total)? onProgress,
  }) {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final existing = _layoutDownloadOperations[slug];
    if (existing != null) return existing;

    final operation = _downloadAllRiwayahLayouts(
      slug,
      onProgress: onProgress,
    );
    _layoutDownloadOperations[slug] = operation;
    return operation.whenComplete(() {
      if (identical(_layoutDownloadOperations[slug], operation)) {
        _layoutDownloadOperations.remove(slug);
      }
    });
  }

  Future<QuranLayoutDownloadResult> _downloadAllRiwayahLayouts(
    String slug, {
    void Function(int processed, int total)? onProgress,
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

    try {
      final databaseHash =
          await QuranDbService.instance.getActiveDatabaseSha256();
      final manifest = await _loadLayoutManifest(
        riwayahSlug: slug,
        databaseSha256: databaseHash,
        client: client,
      );
      if (_cancelledLayoutDownloads.contains(slug)) {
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
      for (var firstPage = 1; firstPage <= totalPages; firstPage += batchSize) {
        if (_cancelledLayoutDownloads.contains(slug)) break;
        final lastPage = (firstPage + batchSize - 1).clamp(1, totalPages);
        final pages = List<int>.generate(
          lastPage - firstPage + 1,
          (index) => firstPage + index,
        );
        final results = await Future.wait(pages.map((page) async {
          try {
            final specs = await _loadPageSpecs(
              pageNumber: page,
              riwayahId: slug,
              client: client,
            );
            return (page: page, available: specs.isNotEmpty);
          } catch (error) {
            debugPrint('Offline layout download failed for $slug page $page: $error');
            return (page: page, available: false);
          }
        }));
        for (final result in results) {
          if (result.available) {
            available++;
          } else if (!_cancelledLayoutDownloads.contains(slug)) {
            failedPages.add(result.page);
          }
          processed++;
        }
        onProgress?.call(processed, totalPages);
      }
      return QuranLayoutDownloadResult(
        processedPages: processed,
        availablePages: available,
        failedPages: List<int>.unmodifiable(failedPages),
        cancelled: _cancelledLayoutDownloads.contains(slug),
      );
    } finally {
      _layoutDownloadClients.remove(slug);
      client.close();
      _cancelledLayoutDownloads.remove(slug);
    }
  }

  bool cancelRiwayahLayoutsDownload(String riwayahId) {
    final slug = _normalizeRiwayahSlug(riwayahId);
    final client = _layoutDownloadClients[slug];
    if (client == null) return false;
    _cancelledLayoutDownloads.add(slug);
    client.close();
    return true;
  }

  /// جلب مواصفات السطور مع مشاركة الطلبات الجارية وتخزين محدود للذاكرة.
  Future<List<QuranRawLineSpec>> _loadPageSpecs({
    required int pageNumber,
    required String riwayahId,
    http.Client? client,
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
    final databaseHash =
        await QuranDbService.instance.getActiveDatabaseSha256();
    final cacheKey = '${slug}_${databaseHash}_$pageNumber';

    final cached = _getCachedPageSpecs(cacheKey);
    if (cached != null) return cached;

    final pending = _pageSpecsInFlight[cacheKey];
    if (pending != null) return pending;

    final future = _loadPageSpecsUncached(
      pageNumber: pageNumber,
      riwayahSlug: slug,
      databaseSha256: databaseHash,
      cacheKey: cacheKey,
      client: client,
    );
    _pageSpecsInFlight[cacheKey] = future;

    try {
      return await future;
    } finally {
      if (identical(_pageSpecsInFlight[cacheKey], future)) {
        _pageSpecsInFlight.remove(cacheKey);
      }
    }
  }

  Future<List<QuranRawLineSpec>> _loadPageSpecsUncached({
    required int pageNumber,
    required String riwayahSlug,
    required String databaseSha256,
    required String cacheKey,
    http.Client? client,
  }) async {
    final manifest = await _loadLayoutManifest(
      riwayahSlug: riwayahSlug,
      databaseSha256: databaseSha256,
      client: client,
    );
    if (manifest == null || pageNumber > (manifest['total_pages'] as int)) {
      return const <QuranRawLineSpec>[];
    }

    final paddedPage = pageNumber.toString().padLeft(3, '0');
    final fileName = 'page_$paddedPage.json';
    final layoutDir = await _getLayoutDirectory(riwayahSlug, databaseSha256);
    final localFile = File(p.join(layoutDir.path, fileName));

    if (await localFile.exists()) {
      try {
        final specs = _parsePageJson(
          await localFile.readAsString(),
          pageNumber: pageNumber,
        );
        if (specs.isNotEmpty) {
          final pageAyahs =
              await QuranDbService.instance.getAyahsByPage(pageNumber);
          _validateSpecsAgainstPageAyahs(specs, pageAyahs);
          _cachePageSpecs(cacheKey, specs);
          return specs;
        }
      } catch (error) {
        if (await localFile.exists()) await localFile.delete();
        debugPrint('Ignoring invalid cached layout $riwayahSlug/$fileName: $error');
      }
    }

    try {
      final url = Uri.parse('$_githubBaseUrl/$riwayahSlug/pages/$fileName');
      final response = await (client?.get(url) ?? http.get(url))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return const <QuranRawLineSpec>[];
      final specs = _parsePageJson(response.body, pageNumber: pageNumber);
      if (specs.isEmpty) return const <QuranRawLineSpec>[];
      final pageAyahs =
          await QuranDbService.instance.getAyahsByPage(pageNumber);
      _validateSpecsAgainstPageAyahs(specs, pageAyahs);
      await _writeAtomically(localFile, response.body);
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
  }) {
    final decoded = QuranLayoutPackageValidator.validatePage(
      jsonString,
      expectedPage: pageNumber,
    );
    final lines = decoded['lines'] as List<dynamic>;
    return List<QuranRawLineSpec>.unmodifiable(
      lines.map((line) => QuranRawLineSpec.fromJson(
        line as Map<String, dynamic>,
      )),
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
    );

    if (specs.isEmpty) return [];
    _validateSpecsAgainstPageAyahs(specs, pageAyahs);

    final Map<String, List<String>> wordsBySurahAndAyah = {};
    for (final a in pageAyahs) {
      final key = '${a.surahNumber}_${a.ayahNumber}';
      wordsBySurahAndAyah[key] = extractAyahWords(a.text);
    }

    final List<QuranLineLayout> lines = [];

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

      lines.add(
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

    final List<QuranPageCanvasItem> items = [];
    final Set<int> introducedSurahs = {};
    final bool isHafs = riwayahId.toLowerCase() == 'hafs';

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
        items.add(QuranPageCanvasItem.surahHeader(
          surahNumber: tokenSurah,
          surahName: diwaniFormattedName,
        ));

        // 2. فحص وضبط البسملة التراثية رقم 43
        final bool skipBasmalahForFatihahInHafs = (tokenSurah == 1 && isHafs);
        final bool skipBasmalahForTawbah = (tokenSurah == 9);

        if (!skipBasmalahForFatihahInHafs && !skipBasmalahForTawbah) {
          items.add(QuranPageCanvasItem.basmalah(
            surahNumber: tokenSurah,
            glyph: '43',
          ));
        }
      }

      // 3. السطر القرآني
      items.add(QuranPageCanvasItem.verseLine(
        surahNumber: tokenSurah,
        lineLayout: line,
      ));
    }

    return items;
  }
}
