// ============================================================================
// FILE: lib/features/quran/models/quran_page_layout_model.dart
// Description: نموذج ومحرك اللوح المصحفي الموحد فائق السلاسة (Smooth Canvas Flow Engine)
// التعديلات الهندسية:
// 1. إضافة محرك المزامنة الصامتة في الخلفية لتنزيل صفحات الرواية بهدوء وبأقل استهلاك للموارد.
// 2. ترقية نظام التحميل الاستباقي (Sliding Window Prefetcher) ليكون غير حاجز نهائياً للـ UI.
// 3. الحفاظ الصارم على نماذج السطور والكلمات والبسملات وضوابط الفاتحة والتوبة.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/quran_db_service.dart';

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
    final type = json['type'] as String? ?? 'word';
    final isMarker = (type == 'ayah_marker');
    return QuranLineBoundary(
      isAyahMarker: isMarker,
      surahNumber: (json['surah'] as num?)?.toInt() ?? 1,
      ayahNumber: (json['ayah'] as num?)?.toInt() ?? 1,
      wordIndex: isMarker
          ? ((json['number'] as num?)?.toInt() ?? 0)
          : ((json['wordIndex'] as num?)?.toInt() ?? 1),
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

    return QuranRawLineSpec(
      lineNumber: (json['line'] as num?)?.toInt() ?? 1,
      start: QuranLineBoundary.fromJson(rawStart as Map<String, dynamic>),
      end: QuranLineBoundary.fromJson(rawEnd as Map<String, dynamic>),
      yTop: (json['y_top'] as num?)?.toDouble() ?? 0.0,
      yBottom: (json['y_bottom'] as num?)?.toDouble() ?? 34.0,
      xStart: (json['x_start'] as num?)?.toDouble() ?? 345.0,
      xEnd: (json['x_end'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// خدمة إدارة وتجميع أسطر المصحف الشريف المستندة بالكامل إلى قاعدة بيانات SQLite
class QuranLayoutService {
  QuranLayoutService._();
  static final QuranLayoutService instance = QuranLayoutService._();

  // كاش LRU صغير لمواصفات الصفحات؛ لا نحتفظ بتخطيطات المصحف كلها في الذاكرة.
  // المفتاح: "riwayahSlug_pageNum".
  final Map<String, List<QuranRawLineSpec>> _pageSpecsCache = {};
  static const int _maxPageSpecsCache = 24;

  // مشاركة Future واحد للصفحة نفسها لمنع تكرار قراءة الملف أو طلب الشبكة.
  final Map<String, Future<List<QuranRawLineSpec>>> _pageSpecsInFlight = {};

  // راصد لمنع تكرار المزامنة الخلفية لنفس الرواية في آن واحد.
  final Set<String> _activeSyncingRiwayahs = {};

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
  static const String _githubBaseUrl =
      'https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/main/output';

  static String _normalizeRiwayahSlug(String riwayahId) {
    switch (riwayahId.toLowerCase()) {
      case 'warsh':
        return 'warsh';
      case 'douri':
        return 'douri';
      case 'qaloun':
      case 'qalun':
        return 'qalun';
      default:
        return riwayahId.toLowerCase();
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
  Future<Directory> _getLayoutDirectory(String riwayahSlug) async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'mushaf_layouts', riwayahSlug));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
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

        final key = '${riwayahId}_$page';
        if (_pageSpecsCache.containsKey(key) ||
            _pageSpecsInFlight.containsKey(key)) {
          continue;
        }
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

  /// مزامنة بعيدة المدى منخفضة الأولوية لتنزيل التخطيطات غير المتوفرة محلياً.
  /// لا نفكّ JSON ولا نضيف كل الصفحات إلى كاش الذاكرة أثناء المزامنة؛ تُحلَّل
  /// الصفحة عند الحاجة إليها فقط، مما يقلل ضغط المعالج والذاكرة أثناء القراءة.
  Future<void> syncRiwayahLayoutsInBackground(String riwayahId) async {
    final slug = _normalizeRiwayahSlug(riwayahId);
    if (_activeSyncingRiwayahs.contains(slug)) return;

    _activeSyncingRiwayahs.add(slug);
    final client = http.Client();

    try {
      final layoutDir = await _getLayoutDirectory(slug);

      for (int page = 1; page <= 604; page++) {
        final padded = page.toString().padLeft(3, '0');
        final fileName = 'page_$padded.json';
        final localFile = File(p.join(layoutDir.path, fileName));
        final cacheKey = '${slug}_$page';

        // إذا كانت الصفحة قيد التجهيز للعرض، نترك طلبها لذلك المسار.
        if (_pageSpecsInFlight.containsKey(cacheKey)) continue;

        try {
          if (await localFile.exists() && await localFile.length() > 20) {
            continue;
          }

          final url = Uri.parse('$_githubBaseUrl/$slug/pages/$fileName');
          final response = await client
              .get(url)
              .timeout(const Duration(seconds: 8));

          if (response.statusCode == 200 && response.body.length > 20) {
            await _saveLayoutLocally(slug, fileName, response.body);
          }
        } catch (e) {
          // فشل صفحة واحدة لا ينبغي أن يوقف تنزيل الصفحات الأخرى.
          debugPrint('Layout background sync failed for $slug page $page: $e');
        }

        // إفساح المجال لإطارات الواجهة بين عمليات التنزيل.
        await Future.delayed(const Duration(milliseconds: 35));
      }
    } catch (e) {
      debugPrint('Background layout sync error for $slug: $e');
    } finally {
      client.close();
      _activeSyncingRiwayahs.remove(slug);
    }
  }

  /// التحقق من عدد الصفحات المخزنة محلياً لهذه الرواية
  Future<int> getDownloadedLayoutsCount(String riwayahId) async {
    final slug = _normalizeRiwayahSlug(riwayahId);
    try {
      final layoutDir = await _getLayoutDirectory(slug);
      if (!layoutDir.existsSync()) return 0;
      final files = layoutDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json') && f.lengthSync() > 20)
          .toList();
      return files.length;
    } catch (_) {
      return 0;
    }
  }

  /// جلب مواصفات السطور مع مشاركة الطلبات الجارية وتخزين محدود للذاكرة.
  Future<List<QuranRawLineSpec>> _loadPageSpecs({
    required int pageNumber,
    required String riwayahId,
  }) async {
    if (pageNumber < 1 || pageNumber > 604) {
      return const <QuranRawLineSpec>[];
    }

    final slug = _normalizeRiwayahSlug(riwayahId);
    final cacheKey = '${slug}_$pageNumber';

    final cached = _getCachedPageSpecs(cacheKey);
    if (cached != null) return cached;

    final pending = _pageSpecsInFlight[cacheKey];
    if (pending != null) return pending;

    final future = _loadPageSpecsUncached(
      pageNumber: pageNumber,
      riwayahSlug: slug,
      cacheKey: cacheKey,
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
    required String cacheKey,
  }) async {
    final paddedPage = pageNumber.toString().padLeft(3, '0');
    final fileName = 'page_$paddedPage.json';

    // 1. التخزين المحلي الدائم على الهاتف.
    try {
      final layoutDir = await _getLayoutDirectory(riwayahSlug);
      final localFile = File(p.join(layoutDir.path, fileName));

      if (await localFile.exists() && await localFile.length() > 20) {
        final content = await localFile.readAsString();
        final specs = _parsePageJson(content);
        if (specs.isNotEmpty) {
          _cachePageSpecs(cacheKey, specs);
          return specs;
        }
      }
    } catch (e) {
      debugPrint('Error reading local layout file: $e');
    }

    // 2. Assets المضمّنة في التطبيق، إن وجدت.
    try {
      final assetPath = 'assets/data/layouts/$riwayahSlug/$fileName';
      final assetContent = await rootBundle.loadString(assetPath);
      if (assetContent.isNotEmpty) {
        final specs = _parsePageJson(assetContent);
        if (specs.isNotEmpty) {
          _cachePageSpecs(cacheKey, specs);
          return specs;
        }
      }
    } catch (_) {}

    // 3. طلب مباشر عند الحاجة فقط، مع حفظ التخطيط محلياً.
    try {
      final url = Uri.parse('$_githubBaseUrl/$riwayahSlug/pages/$fileName');
      final response = await http.get(url).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200 && response.body.length > 20) {
        final specs = _parsePageJson(response.body);
        if (specs.isNotEmpty) {
          _cachePageSpecs(cacheKey, specs);
          await _saveLayoutLocally(riwayahSlug, fileName, response.body);
          return specs;
        }
      }
    } catch (e) {
      debugPrint(
        'Error fetching layout from GitHub for $riwayahSlug page $pageNumber: $e',
      );
    }

    return const <QuranRawLineSpec>[];
  }

  Future<void> _saveLayoutLocally(
    String slug,
    String fileName,
    String content,
  ) async {
    try {
      final layoutDir = await _getLayoutDirectory(slug);
      final targetFile = File(p.join(layoutDir.path, fileName));
      // اسم مؤقت فريد لتفادي تصادم كتابة طلبين متزامنين للصفحة نفسها.
      final tmpFile = File(
        p.join(layoutDir.path, '$fileName.${DateTime.now().microsecondsSinceEpoch}.tmp'),
      );

      await tmpFile.writeAsString(content, flush: true);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tmpFile.rename(targetFile.path);
    } catch (e) {
      debugPrint('Error saving layout $slug/$fileName: $e');
    }
  }

  List<QuranRawLineSpec> _parsePageJson(String jsonString) {
    try {
      final dynamic decoded = json.decode(jsonString);
      List<dynamic>? linesList;

      if (decoded is Map<String, dynamic> && decoded['lines'] is List) {
        linesList = decoded['lines'] as List<dynamic>;
      } else if (decoded is List) {
        linesList = decoded;
      }

      if (linesList != null) {
        return linesList
            .whereType<Map<String, dynamic>>()
            .map((l) => QuranRawLineSpec.fromJson(l))
            .toList();
      }
    } catch (e) {
      debugPrint('Error parsing layout JSON: $e');
    }
    return [];
  }

  /// تجميع وتوليد أسطر الصفحة المصحفية بالربط المحكم بين مواصفات التخطيط وآيات SQLite
  Future<List<QuranLineLayout>> getPageLines({
    required int pageNumber,
    required List<AyahItem> pageAyahs,
    required String riwayahId,
  }) async {
    if (pageAyahs.isEmpty) return [];

    final specs = await _loadPageSpecs(
      pageNumber: pageNumber,
      riwayahId: riwayahId,
    );

    if (specs.isEmpty) return [];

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
