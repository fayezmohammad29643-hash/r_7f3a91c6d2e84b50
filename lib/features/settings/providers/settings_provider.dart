// ============================================================================
// FILE: lib/features/settings/providers/settings_provider.dart
// Description: مزود الإعدادات العامة مع إضافة خيار التحكم في سماكة وغمق خط المصحف
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adhan/adhan.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../prayer_times/models/app_settings.dart';
import '../widgets/schedule_background_image.dart';

/// نموذج بيانات صوت الأذان أو التكبيرات
class AdhanSoundModel {
  final String id;
  final String nameAr;
  final String nameEn;
  final bool isCustom;
  final bool isDefault;
  final String downloadUrl;
  final String? localFilePath;

  const AdhanSoundModel({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    this.isCustom = false,
    this.isDefault = false,
    this.downloadUrl = '',
    this.localFilePath,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'nameAr': nameAr,
      'nameEn': nameEn,
      'isCustom': isCustom,
      'isDefault': isDefault,
      'downloadUrl': downloadUrl,
      'localFilePath': localFilePath,
    };
  }

  factory AdhanSoundModel.fromMap(Map<String, dynamic> map) {
    return AdhanSoundModel(
      id: map['id'] ?? '',
      nameAr: map['nameAr'] ?? '',
      nameEn: map['nameEn'] ?? '',
      isCustom: map['isCustom'] ?? false,
      isDefault: map['isDefault'] ?? false,
      downloadUrl: map['downloadUrl'] ?? '',
      localFilePath: map['localFilePath'],
    );
  }
}

/// صورة خلفية محفوظة مستقلة، مع إعدادات تعديلها الخاصة.
class AppBackgroundImage {
  const AppBackgroundImage({
    required this.path,
    this.bakedPath,
    this.edit = const ScheduleBackgroundEdit(),
  });

  final String path;
  final String? bakedPath;
  final ScheduleBackgroundEdit edit;
  String get displayPath => bakedPath ?? path;

  Map<String, dynamic> toJson() => {
    'path': path,
    'bakedPath': bakedPath,
    'edit': edit.toJson(),
  };

  factory AppBackgroundImage.fromJson(Map<String, dynamic> json) =>
      AppBackgroundImage(
        path: json['path'] as String,
        bakedPath: json['bakedPath'] as String?,
        edit: json['edit'] is Map<String, dynamic>
            ? ScheduleBackgroundEdit.fromJson(
                json['edit'] as Map<String, dynamic>,
              )
            : const ScheduleBackgroundEdit(),
      );
}

class SettingsProvider with ChangeNotifier {
  static const String _supabaseAudioBaseUrl = AppConstants.supabaseAudioBaseUrl;

  static const String _keyPaletteId = 'app_palette_id';
  static const String _keyCustomPaletteColor = 'app_custom_palette_color';
  static const String _keyLanguage = 'app_language';
  static const String _keyTheme = 'app_theme';
  static const String _keyMethod = 'calc_method';
  static const String _keyMadhab = 'calc_madhab';
  static const String _keyHijriAdj = 'hijri_adjustment';
  static const String _keyArabicDigits = 'is_arabic_digits';
  static const String _keyQuranFontSize = 'quran_font_size';
  static const String _keyIsQuranBold =
      'is_quran_bold'; // مفتاح سماكة وغمق خط المصحف
  static const String _keyMushafDisplayMode = 'mushaf_display_mode';
  static const String _keyIsAutoLoc = 'is_auto_location';
  static const String _keyLat = 'loc_latitude';
  static const String _keyLng = 'loc_longitude';
  static const String _keyCity = 'loc_city';
  static const String _keyCountry = 'loc_country';
  static const String _keyOffsetPrefix = 'offset_';
  static const String _keyIqamahOffsetPrefix = 'iqamah_offset_';
  static const String _keyNotifPrefix = 'notif_';
  static const String _keyIqamahNotifPrefix = 'iqamah_notif_';
  static const String _keyPrayerAdhanPrefix = 'prayer_adhan_for_';
  static const String _keyDownloadedAdhans = 'downloaded_adhans_list';
  static const String _keyCustomSounds = 'custom_user_sounds_list';
  static const String _keyScheduleBackgroundColor = 'schedule_background_color';
  static const String _keyScheduleBackgroundImage = 'schedule_background_image';
  static const String _keyScheduleBackgroundEdit =
      'schedule_background_edit_v3';
  static const String _keyScheduleBackgroundBaked = 'schedule_background_baked';
  static const String _keyAppBackgroundImages = 'app_background_images_v1';
  static const String _backgroundDirName = 'schedule_backgrounds';
  static const String _keyTaskTextScale = 'schedule_task_text_scale';
  static const String _keyScheduleFabPosition = 'schedule_fab_position';
  static const String _keyShowScheduleHours = 'schedule_show_hours';
  static const String _keySwipeRightAction = 'schedule_swipe_right_action';
  static const String _keySwipeLeftAction = 'schedule_swipe_left_action';
  static const String _keyTaskCornerRadius = 'schedule_task_corner_radius';

  bool _isLoading = true;
  AppSettings _settings = const AppSettings();

  String _languageCode = 'ar';
  String _themeMode = 'system';
  double _quranFontSize = 12.0;
  bool _isQuranBold = true; // غامق بشكل افتراضي كما أحببته
  String _mushafDisplayMode = 'vertical';
  int _scheduleBackgroundColor = 0xFFFFFFFF;
  int? _customPaletteColor;
  final List<AppBackgroundImage> _backgroundImages = [];
  String? _scheduleBackgroundImagePath;
  String? _scheduleBackgroundBakedPath;
  ScheduleBackgroundEdit _scheduleBackgroundEdit =
      const ScheduleBackgroundEdit();
  double _taskTextScale = 1.0;
  String _scheduleFabPosition = 'center';
  bool _showScheduleHours = true;
  String _swipeRightAction = 'delete';
  String _swipeLeftAction = 'edit';
  double _taskCornerRadius = 12;

  final AudioPlayer _audioPlayer = AudioPlayer();
  String? _playingAdhanId;
  StreamSubscription? _playerCompleteSub;

  final Map<String, http.Client> _activeDownloadClients = {};

  final List<AdhanSoundModel> _builtInAdhans = [
    const AdhanSoundModel(
      id: 'qattami_takbirat',
      nameAr: 'تكبيرات - ناصر القطامي',
      nameEn: 'Takbirat - Nasser Al-Qatami',
      isDefault: true,
      downloadUrl: '$_supabaseAudioBaseUrl/qattami_takbirat.mp3',
    ),
    const AdhanSoundModel(
      id: 'alnafees_takbirat',
      nameAr: 'تكبيرات - أحمد النفيس',
      nameEn: 'Takbirat - Ahmad Al-Nafees',
      isDefault: true,
      downloadUrl: '$_supabaseAudioBaseUrl/alnafees_takbirat.mp3',
    ),
    const AdhanSoundModel(
      id: 'mishary_takbirat',
      nameAr: 'تكبيرات - مشاري العفاسي',
      nameEn: 'Takbirat - Mishary Alafasy',
      isDefault: true,
      downloadUrl: '$_supabaseAudioBaseUrl/mishary_takbirat.mp3',
    ),
    const AdhanSoundModel(
      id: 'qattami',
      nameAr: 'أذان ناصر القطامي',
      nameEn: 'Nasser Al-Qatami Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/qattami.mp3',
    ),
    const AdhanSoundModel(
      id: 'alnafees',
      nameAr: 'أذان أحمد النفيس',
      nameEn: 'Ahmad Al-Nafees Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/alnafees.mp3',
    ),
    const AdhanSoundModel(
      id: 'mishary_alafasy',
      nameAr: 'أذان مشاري راشد العفاسي',
      nameEn: 'Mishary Rashid Alafasy Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/Mishary_Rashid_Alafasy.1.mp3',
    ),
    const AdhanSoundModel(
      id: 'arkani',
      nameAr: 'أذان إبراهيم الأركاني',
      nameEn: 'Ibrahim Al-Arkani Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/arkani.mp3',
    ),
    const AdhanSoundModel(
      id: 'daghriri',
      nameAr: 'أذان حمد دغريري',
      nameEn: 'Hamad Daghriri Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/daghriri.mp3',
    ),
    const AdhanSoundModel(
      id: 'islam_sobhi',
      nameAr: 'أذان إسلام صبحي',
      nameEn: 'Islam Sobhi Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/Islam.mp3',
    ),
    const AdhanSoundModel(
      id: 'mansor_salmi',
      nameAr: 'أذان منصور السالمي',
      nameEn: 'Mansoor Al-Salmi Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/mansor.mp3',
    ),
    const AdhanSoundModel(
      id: 'abdulbasit',
      nameAr: 'أذان الشيخ عبد الباسط عبد الصمد',
      nameEn: 'Abdulbasit Abdulsamad Adhan',
      isDefault: false,
      downloadUrl: '$_supabaseAudioBaseUrl/abdulbasit.mp3',
    ),
  ];

  final List<AdhanSoundModel> _customAdhans = [];
  final Set<String> _downloadedAdhans = {};

  final Map<String, String> _selectedPrayerAdhans = {
    'fajr': 'qattami',
    'dhuhr': 'qattami',
    'asr': 'qattami',
    'maghrib': 'qattami',
    'isha': 'qattami',
  };

  final Map<String, int> _prayerOffsets = {
    'fajr': 0,
    'sunrise': 0,
    'dhuhr': 0,
    'asr': 0,
    'maghrib': 0,
    'isha': 0,
  };

  final Map<String, int> _iqamahOffsets = {
    'fajr': 20,
    'dhuhr': 15,
    'asr': 15,
    'maghrib': 10,
    'isha': 15,
  };

  final Map<String, bool> _prayerNotifications = {
    'fajr': true,
    'sunrise': false,
    'dhuhr': true,
    'asr': true,
    'maghrib': true,
    'isha': true,
  };

  final Map<String, bool> _iqamahNotifications = {
    'fajr': true,
    'dhuhr': true,
    'asr': true,
    'maghrib': true,
    'isha': true,
  };

  bool get isLoading => _isLoading;
  AppSettings get settings => _settings;
  String get languageCode => _languageCode;
  String get themeMode => _themeMode;
  double get quranFontSize => _quranFontSize;
  bool get isQuranBold => _isQuranBold;
  String get mushafDisplayMode => _mushafDisplayMode;
  bool get isHorizontalMushaf => _mushafDisplayMode == 'horizontal';
  Color get appBackgroundColor => Color(_scheduleBackgroundColor);
  Color get scheduleBackgroundColor => appBackgroundColor;
  bool get isAppBackgroundDark => appBackgroundColor.computeLuminance() < 0.45;
  Color get appBackgroundTextColor =>
      isAppBackgroundDark ? Colors.white : AppColors.textPrimary;
  Color get appBackgroundSecondaryTextColor =>
      isAppBackgroundDark ? Colors.white70 : AppColors.textSecondary;
  String? get scheduleBackgroundImagePath => _scheduleBackgroundImagePath;
  // اسم عام للخلفية، لأن الصورة واللون يطبّقان على واجهات التطبيق كلها.
  String? get appBackgroundImagePath => _scheduleBackgroundImagePath;
  // المسار لا يُحفظ إلا بعد التأكد من وجود الملف، فلا حاجة لفحص القرص في كل بناء.
  bool get hasScheduleBackgroundImage => _scheduleBackgroundImagePath != null;
  bool get hasAppBackgroundImage => hasScheduleBackgroundImage;
  bool get scheduleBackgroundHasBaked => _scheduleBackgroundBakedPath != null;

  /// الملف الذي يُرسم فعليًا: نسخة المنحنيات المخبوزة إن وُجدت وإلا الأصلية.
  String? get scheduleBackgroundDisplayPath =>
      _scheduleBackgroundBakedPath ?? _scheduleBackgroundImagePath;
  String? get appBackgroundDisplayPath => scheduleBackgroundDisplayPath;
  ScheduleBackgroundEdit get scheduleBackgroundEdit => _scheduleBackgroundEdit;
  ScheduleBackgroundEdit get appBackgroundImageEdit => _scheduleBackgroundEdit;
  double get taskTextScale => _taskTextScale;
  String get scheduleFabPosition => _scheduleFabPosition;
  bool get showScheduleHours => _showScheduleHours;
  String get swipeRightAction => _swipeRightAction;
  String get swipeLeftAction => _swipeLeftAction;
  double get taskCornerRadius => _taskCornerRadius;

  String? get playingAdhanId => _playingAdhanId;
  Set<String> get downloadedAdhans => Set.unmodifiable(_downloadedAdhans);
  Map<String, String> get selectedPrayerAdhans =>
      Map.unmodifiable(_selectedPrayerAdhans);
  List<AdhanSoundModel> get availableAdhans => [
    ..._builtInAdhans,
    ..._customAdhans,
  ];

  int get currentPaletteId =>
      _customPaletteColor == null ? _settings.paletteId : -1;
  AppPalette get currentPalette => _customPaletteColor == null
      ? AppColors.getPalette(_settings.paletteId)
      : AppColors.createCustomPalette(Color(_customPaletteColor!));
  Color? get customPaletteColor =>
      _customPaletteColor == null ? null : Color(_customPaletteColor!);
  List<AppBackgroundImage> get appBackgroundImages =>
      List.unmodifiable(_backgroundImages);
  CalculationMethod get calculationMethod => _settings.calculationMethod;
  Madhab get madhab => _settings.madhab;
  int get hijriAdjustment => _settings.hijriOffsetDays;
  bool get isArabicDigits => _settings.isArabicDigits;
  bool get isAutoLocation => _settings.isAutoLocation;
  double get latitude => _settings.latitude;
  double get longitude => _settings.longitude;
  String get cityName => _settings.cityName;
  String get countryName => _settings.countryName;

  Map<String, int> get prayerOffsets => Map.unmodifiable(_prayerOffsets);
  Map<String, int> get iqamahOffsets => Map.unmodifiable(_iqamahOffsets);
  Map<String, bool> get prayerNotifications =>
      Map.unmodifiable(_prayerNotifications);
  Map<String, bool> get iqamahNotifications =>
      Map.unmodifiable(_iqamahNotifications);

  SettingsProvider() {
    _initAudioListeners();
    _loadSettings();
  }

  void _initAudioListeners() {
    _playerCompleteSub = _audioPlayer.onPlayerComplete.listen((_) {
      _playingAdhanId = null;
      notifyListeners();
    });
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final savedPaletteId = prefs.getInt(_keyPaletteId) ?? 0;
      _customPaletteColor = prefs.getInt(_keyCustomPaletteColor);
      // Palette 3 was the removed warm terracotta palette in previous versions.
      final validPaletteIds = AppColors.palettes
          .map((palette) => palette.id)
          .toSet();
      final paletteId = validPaletteIds.contains(savedPaletteId)
          ? savedPaletteId
          : 0;
      if (paletteId != savedPaletteId)
        await prefs.setInt(_keyPaletteId, paletteId);
      _languageCode = prefs.getString(_keyLanguage) ?? 'ar';
      _themeMode = prefs.getString(_keyTheme) ?? 'system';
      _quranFontSize = prefs.getDouble(_keyQuranFontSize) ?? 12.0;
      _isQuranBold = prefs.getBool(_keyIsQuranBold) ?? true;
      _mushafDisplayMode = prefs.getString(_keyMushafDisplayMode) ?? 'vertical';
      // إزالة مفاتيح نمط التخطيط القديمة؛ لم تعد هذه الزخارف جزءًا من شاشة الجدول.
      await prefs.remove('schedule_dotted_line_style');
      await prefs.remove('schedule_layout_style');
      await prefs.remove('schedule_dot_spacing');
      await prefs.remove('schedule_pattern_contrast');
      final savedBackgroundColor =
          prefs.getInt(_keyScheduleBackgroundColor) ?? 0xFFFFFFFF;
      const builtInBackgroundColors = <int>{
        0xFFFFFFFF,
        0xFFF4F8FC,
        0xFFF6F8F6,
        0xFFFFF8EF,
        0xFFE2EFE7,
        0xFFEBF1F7,
        0xFFF7ECEF,
        0xFFEDF3EC,
        0xFFF3EDF2,
        0xFFEEF2F6,
        0xFFEDF1EC,
      };
      // إذا كان المستخدم قد خصّص لون الخلفية في إصدار أقدم، ننقله إلى لون السمة.
      if (_customPaletteColor == null &&
          !builtInBackgroundColors.contains(savedBackgroundColor)) {
        _customPaletteColor = savedBackgroundColor;
        await prefs.setInt(_keyCustomPaletteColor, savedBackgroundColor);
        _scheduleBackgroundColor = 0xFFF6F8F6;
        await prefs.setInt(
          _keyScheduleBackgroundColor,
          _scheduleBackgroundColor,
        );
      } else {
        _scheduleBackgroundColor = savedBackgroundColor;
      }
      final legacyActivePath = await _resolveBackgroundPath(
        prefs,
        _keyScheduleBackgroundImage,
        prefs.getString(_keyScheduleBackgroundImage),
      );
      final legacyBakedPath = legacyActivePath == null
          ? null
          : await _resolveBackgroundPath(
              prefs,
              _keyScheduleBackgroundBaked,
              prefs.getString(_keyScheduleBackgroundBaked),
            );
      var legacyEdit = const ScheduleBackgroundEdit();
      final legacyEditJson = prefs.getString(_keyScheduleBackgroundEdit);
      if (legacyEditJson != null) {
        try {
          legacyEdit = ScheduleBackgroundEdit.fromJson(
            jsonDecode(legacyEditJson) as Map<String, dynamic>,
          );
        } catch (_) {}
      }

      _backgroundImages.clear();
      final storedImagesJson = prefs.getString(_keyAppBackgroundImages);
      if (storedImagesJson != null) {
        try {
          final decoded = jsonDecode(storedImagesJson) as List<dynamic>;
          for (final value in decoded) {
            if (value is! Map<String, dynamic>) continue;
            final rawImage = AppBackgroundImage.fromJson(value);
            final imagePath = await _resolveStoredBackgroundPath(rawImage.path);
            if (imagePath == null) continue;
            final bakedPath = rawImage.bakedPath == null
                ? null
                : await _resolveStoredBackgroundPath(rawImage.bakedPath!);
            _backgroundImages.add(
              AppBackgroundImage(
                path: imagePath,
                bakedPath: bakedPath,
                edit: rawImage.edit,
              ),
            );
          }
        } catch (error) {
          debugPrint('Could not load saved background images: $error');
        }
      }

      // ترحيل صورة الخلفية القديمة إلى القائمة الجديدة دون فقدانها.
      if (legacyActivePath != null &&
          !_backgroundImages.any(
            (image) => _samePath(image.path, legacyActivePath),
          )) {
        _backgroundImages.add(
          AppBackgroundImage(
            path: legacyActivePath,
            bakedPath: legacyBakedPath,
            edit: legacyEdit,
          ),
        );
      }

      AppBackgroundImage? activeImage;
      if (legacyActivePath != null) {
        for (final image in _backgroundImages) {
          if (_samePath(image.path, legacyActivePath)) {
            activeImage = image;
            break;
          }
        }
      }
      _scheduleBackgroundImagePath = activeImage?.path;
      _scheduleBackgroundBakedPath = activeImage?.bakedPath;
      _scheduleBackgroundEdit =
          activeImage?.edit ?? const ScheduleBackgroundEdit();
      await _persistBackground(prefs);
      _taskTextScale = (prefs.getDouble(_keyTaskTextScale) ?? 1.0)
          .clamp(0.85, 1.2)
          .toDouble();
      _scheduleFabPosition =
          prefs.getString(_keyScheduleFabPosition) ?? 'center';
      if (!const {'center', 'left', 'right'}.contains(_scheduleFabPosition))
        _scheduleFabPosition = 'center';
      _showScheduleHours = prefs.getBool(_keyShowScheduleHours) ?? true;
      _swipeRightAction = prefs.getString(_keySwipeRightAction) ?? 'delete';
      _swipeLeftAction = prefs.getString(_keySwipeLeftAction) ?? 'edit';
      if (!const {'edit', 'delete'}.contains(_swipeRightAction))
        _swipeRightAction = 'delete';
      if (!const {'edit', 'delete'}.contains(_swipeLeftAction))
        _swipeLeftAction = 'edit';
      _taskCornerRadius = (prefs.getDouble(_keyTaskCornerRadius) ?? 12)
          .clamp(0, 28)
          .toDouble();

      final savedDownloads = prefs.getStringList(_keyDownloadedAdhans);
      if (savedDownloads != null) {
        _downloadedAdhans.addAll(savedDownloads);
      }

      final customJsonList = prefs.getStringList(_keyCustomSounds);
      if (customJsonList != null) {
        _customAdhans.clear();
        for (final item in customJsonList) {
          try {
            final model = AdhanSoundModel.fromMap(json.decode(item));
            if (model.localFilePath != null &&
                File(model.localFilePath!).existsSync()) {
              _customAdhans.add(model);
              _downloadedAdhans.add(model.id);
            }
          } catch (_) {}
        }
      }

      final audioDir = await _getAudioDirectory();
      for (final adhan in _builtInAdhans) {
        final file = File(p.join(audioDir.path, '${adhan.id}.mp3'));
        if (file.existsSync() && file.lengthSync() > 1024) {
          _downloadedAdhans.add(adhan.id);
        }
      }

      // Migrate the previous default Takbirat tracks to full Adhan tracks.
      // Existing installations have these IDs persisted, so changing only the
      // constructor defaults would leave those users hearing Takbirat instead.
      const legacyAdhanIds = {
        'qattami_takbirat': 'qattami',
        'alnafees_takbirat': 'alnafees',
        'mishary_takbirat': 'mishary_alafasy',
      };
      for (final key in _selectedPrayerAdhans.keys) {
        final preferenceKey = '$_keyPrayerAdhanPrefix$key';
        final savedSoundId = prefs.getString(preferenceKey);
        final currentSoundId = savedSoundId ?? _selectedPrayerAdhans[key]!;
        final migratedSoundId =
            legacyAdhanIds[currentSoundId] ?? currentSoundId;
        _selectedPrayerAdhans[key] = migratedSoundId;
        if (savedSoundId != null && savedSoundId != migratedSoundId) {
          await prefs.setString(preferenceKey, migratedSoundId);
        }
      }

      final savedMethodName = prefs.getString(_keyMethod);
      CalculationMethod method = _settings.calculationMethod;
      if (savedMethodName != null) {
        for (final m in CalculationMethod.values) {
          if (m.name == savedMethodName && m != CalculationMethod.other) {
            method = m;
            break;
          }
        }
      }

      final savedMadhabName = prefs.getString(_keyMadhab);
      Madhab madhab = _settings.madhab;
      if (savedMadhabName != null) {
        for (final md in Madhab.values) {
          if (md.name == savedMadhabName) {
            madhab = md;
            break;
          }
        }
      }

      final hijriOffsetDays =
          prefs.getInt(_keyHijriAdj) ?? _settings.hijriOffsetDays;
      final isArabicDigits =
          prefs.getBool(_keyArabicDigits) ?? _settings.isArabicDigits;
      final isAutoLocation =
          prefs.getBool(_keyIsAutoLoc) ?? _settings.isAutoLocation;
      final latitude = prefs.getDouble(_keyLat) ?? _settings.latitude;
      final longitude = prefs.getDouble(_keyLng) ?? _settings.longitude;
      final cityName = prefs.getString(_keyCity) ?? _settings.cityName;
      final countryName = prefs.getString(_keyCountry) ?? _settings.countryName;

      for (final key in _prayerOffsets.keys) {
        _prayerOffsets[key] = prefs.getInt('$_keyOffsetPrefix$key') ?? 0;
      }

      for (final key in _iqamahOffsets.keys) {
        _iqamahOffsets[key] =
            prefs.getInt('$_keyIqamahOffsetPrefix$key') ?? _iqamahOffsets[key]!;
      }

      for (final key in _prayerNotifications.keys) {
        _prayerNotifications[key] =
            prefs.getBool('$_keyNotifPrefix$key') ?? (key != 'sunrise');
      }

      for (final key in _iqamahNotifications.keys) {
        _iqamahNotifications[key] =
            prefs.getBool('$_keyIqamahNotifPrefix$key') ?? true;
      }

      _settings = _settings.copyWith(
        paletteId: paletteId,
        calculationMethod: method,
        madhab: madhab,
        hijriOffsetDays: hijriOffsetDays,
        isArabicDigits: isArabicDigits,
        isAutoLocation: isAutoLocation,
        latitude: latitude,
        longitude: longitude,
        cityName: cityName,
        countryName: countryName,
        manualPrayerOffsets: Map<String, int>.from(_prayerOffsets),
        iqamahDurations: Map<String, int>.from(_iqamahOffsets),
        selectedPrayerAdhans: Map<String, String>.from(_selectedPrayerAdhans),
      );
    } catch (e) {
      debugPrint('Error loading settings: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }

    unawaited(_sweepOrphanBackgrounds());

    // When automatic location was selected, refresh coordinates on launch too.
    // fetchAndSetAutoLocation handles denied permissions and disabled GPS safely.
    if (_settings.isAutoLocation) {
      await fetchAndSetAutoLocation();
    }
  }

  Future<void> setAppBackgroundColor(int value) =>
      setScheduleBackgroundColor(value);

  Future<void> setScheduleBackgroundColor(int value) async {
    final changed = _scheduleBackgroundColor != value;
    final hadImage = _scheduleBackgroundImagePath != null;
    if (!changed && !hadImage) return;
    _scheduleBackgroundColor = value;
    // اختيار لون يعطّل الصورة الحالية فقط، ولا يحذفها من خيارات المستخدم.
    _scheduleBackgroundImagePath = null;
    _scheduleBackgroundBakedPath = null;
    _scheduleBackgroundEdit = const ScheduleBackgroundEdit();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyScheduleBackgroundColor, value);
    await _persistBackground(prefs);
  }

  // ───────────────────────── خلفية الجدول (صورة) ─────────────────────────

  Future<Directory> _getBackgroundDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    final bgDir = Directory(p.join(dir.path, _backgroundDirName));
    if (!await bgDir.exists()) await bgDir.create(recursive: true);
    return bgDir;
  }

  /// على iOS يتغيّر مسار حاوية التطبيق بعد التحديث/الاستعادة فيصبح المسار
  /// المحفوظ قديمًا؛ نبحث عن الملف بنفس الاسم في المكان الحالي.
  Future<String?> _resolveBackgroundPath(
    SharedPreferences prefs,
    String key,
    String? stored,
  ) async {
    if (stored == null) return null;
    if (await File(stored).exists()) return stored;
    final name = p.basename(stored);
    final docs = await getApplicationDocumentsDirectory();
    for (final candidate in [
      p.join(docs.path, _backgroundDirName, name),
      p.join(docs.path, name),
    ]) {
      if (await File(candidate).exists()) {
        await prefs.setString(key, candidate);
        return candidate;
      }
    }
    await prefs.remove(key);
    return null;
  }

  bool _samePath(String a, String b) =>
      p.equals(p.normalize(a), p.normalize(b));

  Future<String?> _resolveStoredBackgroundPath(String stored) async {
    if (await File(stored).exists()) return stored;
    final name = p.basename(stored);
    final docs = await getApplicationDocumentsDirectory();
    for (final candidate in [
      p.join(docs.path, _backgroundDirName, name),
      p.join(docs.path, name),
    ]) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }

  Future<void> _discardBackgroundFile(String? path) async {
    if (path == null) return;
    try {
      await FileImage(File(path)).evict(); // تفريغ نسخة الصورة من كاش Flutter
    } catch (_) {}
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// يحذف ملفات الخلفية التي لم تعد مستخدمة (مثلاً بعد إغلاق التطبيق قبل
  /// انتهاء مهلة التراجع).
  Future<void> _sweepOrphanBackgrounds() async {
    try {
      final dir = await _getBackgroundDirectory();
      final keep = <String>{
        for (final image in _backgroundImages) image.path,
        for (final image in _backgroundImages)
          if (image.bakedPath != null) image.bakedPath!,
      };
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        if (keep.any((path) => _samePath(entity.path, path))) continue;
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _persistBackground(SharedPreferences prefs) async {
    await prefs.setString(
      _keyAppBackgroundImages,
      jsonEncode(_backgroundImages.map((image) => image.toJson()).toList()),
    );
    final path = _scheduleBackgroundImagePath;
    if (path == null) {
      await prefs.remove(_keyScheduleBackgroundImage);
      await prefs.remove(_keyScheduleBackgroundEdit);
      await prefs.remove(_keyScheduleBackgroundBaked);
      return;
    }
    await prefs.setString(_keyScheduleBackgroundImage, path);
    await prefs.setString(
      _keyScheduleBackgroundEdit,
      jsonEncode(_scheduleBackgroundEdit.toJson()),
    );
    if (_scheduleBackgroundBakedPath != null) {
      await prefs.setString(
        _keyScheduleBackgroundBaked,
        _scheduleBackgroundBakedPath!,
      );
    } else {
      await prefs.remove(_keyScheduleBackgroundBaked);
    }
  }

  /// يفتح المعرض ويعيد مسار الصورة الأصلية.
  Future<String?> selectScheduleBackgroundImage() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: false,
        // مهم جدًا: file_picker يضغط الصور افتراضيًا (الجودة ٣٠ في بعض
        // الإصدارات) قبل أن تصل للتطبيق، وهذا سبب تحوّل صور 4K إلى دقة ضعيفة.
        // القيمة ٠ تعطّل الضغط وتُرجع الملف الأصلي.
        compressionQuality: 0,
      );
      return result?.files.single.path;
    } catch (error) {
      debugPrint('Could not select schedule background image: $error');
      return null;
    }
  }

  /// يحفظ الخلفية. الصورة الجديدة تُنسخ بايتًا ببايت (بدون تصغير أو ضغط)
  /// باسم فريد حتى لا يعرض Flutter نسخة قديمة من الكاش. عند تعديل الصورة
  /// المحفوظة نفسها لا يُنسخ شيء؛ تُحدَّث قيم التعديل فقط.
  ///
  /// [bakedPng]: نسخة المنحنيات المخبوزة (إن وُجد تعديل منحنيات).
  /// [keepBaked]: الإبقاء على النسخة المخبوزة الحالية دون إعادة خبز.
  Future<bool> saveScheduleBackground({
    required String sourcePath,
    required ScheduleBackgroundEdit edit,
    Uint8List? bakedPng,
    bool keepBaked = false,
  }) async {
    try {
      final source = File(sourcePath);
      if (!await source.exists()) return false;

      final stamp = DateTime.now().microsecondsSinceEpoch;
      final existingIndex = _backgroundImages.indexWhere(
        (image) => _samePath(image.path, sourcePath),
      );
      final existing = existingIndex < 0
          ? null
          : _backgroundImages[existingIndex];
      var targetPath = existing?.path ?? sourcePath;

      if (existing == null) {
        final dir = await _getBackgroundDirectory();
        var extension = p.extension(sourcePath).toLowerCase();
        if (extension.isEmpty) extension = '.jpg';
        final target = File(p.join(dir.path, 'bg_$stamp$extension'));
        final temp = File('${target.path}.tmp');
        await source.copy(temp.path);
        if (await temp.length() != await source.length()) {
          try {
            await temp.delete();
          } catch (_) {}
          return false;
        }
        await temp.rename(target.path);
        targetPath = target.path;
      }

      String? newBaked;
      if (bakedPng != null) {
        final dir = await _getBackgroundDirectory();
        final file = File(p.join(dir.path, 'bg_${stamp}_curves.png'));
        await file.writeAsBytes(bakedPng, flush: true);
        newBaked = file.path;
      } else if (keepBaked && existing?.bakedPath != null) {
        newBaked = existing!.bakedPath;
      }

      final updated = AppBackgroundImage(
        path: targetPath,
        bakedPath: newBaked,
        edit: edit,
      );
      if (existingIndex >= 0) {
        _backgroundImages[existingIndex] = updated;
      } else {
        _backgroundImages.add(updated);
      }

      _scheduleBackgroundImagePath = targetPath;
      _scheduleBackgroundBakedPath = newBaked;
      _scheduleBackgroundEdit = edit;
      notifyListeners();
      await _persistBackground(await SharedPreferences.getInstance());

      if (existing?.bakedPath != null && existing!.bakedPath != newBaked) {
        await _discardBackgroundFile(existing.bakedPath);
      }
      return true;
    } catch (error) {
      debugPrint('Could not save background image: $error');
      return false;
    }
  }

  /// حذف مجموعة من الصور التي أضافها المستخدم مع إلغاء تفعيلها إن كانت هي الخلفية الحالية.
  Future<void> removeBackgroundImages(Iterable<String> paths) async {
    final selected = paths.toSet();
    if (selected.isEmpty) return;
    final removed = _backgroundImages
        .where((image) => selected.any((path) => _samePath(image.path, path)))
        .toList();
    if (removed.isEmpty) return;

    _backgroundImages.removeWhere(
      (image) => selected.any((path) => _samePath(image.path, path)),
    );
    final activeWasRemoved =
        _scheduleBackgroundImagePath != null &&
        selected.any((path) => _samePath(path, _scheduleBackgroundImagePath!));
    if (activeWasRemoved) {
      _scheduleBackgroundImagePath = null;
      _scheduleBackgroundBakedPath = null;
      _scheduleBackgroundEdit = const ScheduleBackgroundEdit();
    }
    notifyListeners();
    await _persistBackground(await SharedPreferences.getInstance());

    for (final image in removed) {
      await _discardBackgroundFile(image.path);
      if (image.bakedPath != null)
        await _discardBackgroundFile(image.bakedPath);
    }
  }

  Future<void> setTaskTextScale(double value) async {
    final scale = value.clamp(0.85, 1.2).toDouble();
    if (_taskTextScale == scale) return;
    _taskTextScale = scale;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyTaskTextScale, scale);
  }

  Future<void> setScheduleFabPosition(String value) async {
    if (!const {'center', 'left', 'right'}.contains(value) ||
        _scheduleFabPosition == value)
      return;
    _scheduleFabPosition = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyScheduleFabPosition, value);
  }

  Future<void> setShowScheduleHours(bool value) async {
    if (_showScheduleHours == value) return;
    _showScheduleHours = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowScheduleHours, value);
  }

  Future<void> setSwipeActions({String? right, String? left}) async {
    if (right != null && const {'edit', 'delete'}.contains(right))
      _swipeRightAction = right;
    if (left != null && const {'edit', 'delete'}.contains(left))
      _swipeLeftAction = left;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySwipeRightAction, _swipeRightAction);
    await prefs.setString(_keySwipeLeftAction, _swipeLeftAction);
  }

  Future<void> setTaskCornerRadius(double value) async {
    final radius = value.clamp(0, 28).toDouble();
    if (_taskCornerRadius == radius) return;
    _taskCornerRadius = radius;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyTaskCornerRadius, radius);
  }

  Future<void> setMushafDisplayMode(String mode) async {
    if (_mushafDisplayMode == mode) return;
    _mushafDisplayMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyMushafDisplayMode, mode);
    } catch (e) {
      debugPrint('Error saving mushaf display mode: $e');
    }
  }

  Future<void> setQuranFontSize(double size) async {
    final clamped = size.clamp(12.0, 32.0);
    if (_quranFontSize == clamped) return;
    _quranFontSize = clamped;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyQuranFontSize, clamped);
  }

  /// تبديل درجة غمق وسماكة خط المصحف (غامق عريض / عادي)
  Future<void> setQuranBold(bool isBold) async {
    if (_isQuranBold == isBold) return;
    _isQuranBold = isBold;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyIsQuranBold, isBold);
  }

  Future<Directory> _getAudioDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    final audioDir = Directory(p.join(dir.path, 'audio'));
    if (!audioDir.existsSync()) {
      audioDir.createSync(recursive: true);
    }
    return audioDir;
  }

  Future<String> getAudioPathForId(String adhanId) async {
    final custom = _customAdhans.where((a) => a.id == adhanId).firstOrNull;
    if (custom != null && custom.localFilePath != null) {
      return custom.localFilePath!;
    }
    final audioDir = await _getAudioDirectory();
    return p.join(audioDir.path, '$adhanId.mp3');
  }

  bool isDownloading(String adhanId) =>
      _activeDownloadClients.containsKey(adhanId);

  Future<bool> pickAndAddCustomAudio() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp3', 'wav', 'm4a', 'aac', 'ogg'],
      );

      if (result != null && result.files.single.path != null) {
        final sourceFile = File(result.files.single.path!);
        final originalName = result.files.single.name;
        final cleanName = p.basenameWithoutExtension(originalName);

        final audioDir = await _getAudioDirectory();
        final uniqueId = 'custom_${DateTime.now().millisecondsSinceEpoch}';
        final extension = p.extension(originalName);
        final targetPath = p.join(audioDir.path, '$uniqueId$extension');

        await sourceFile.copy(targetPath);

        final customModel = AdhanSoundModel(
          id: uniqueId,
          nameAr: cleanName,
          nameEn: cleanName,
          isCustom: true,
          localFilePath: targetPath,
        );

        _customAdhans.add(customModel);
        _downloadedAdhans.add(uniqueId);
        notifyListeners();

        final prefs = await SharedPreferences.getInstance();
        final list = _customAdhans.map((a) => json.encode(a.toMap())).toList();
        await prefs.setStringList(_keyCustomSounds, list);
        await prefs.setStringList(
          _keyDownloadedAdhans,
          _downloadedAdhans.toList(),
        );

        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Error picking custom audio: $e');
      return false;
    }
  }

  Future<void> removeCustomAudio(String adhanId) async {
    final index = _customAdhans.indexWhere((a) => a.id == adhanId);
    if (index != -1) {
      final model = _customAdhans[index];
      if (model.localFilePath != null) {
        final file = File(model.localFilePath!);
        if (file.existsSync()) file.deleteSync();
      }
      _customAdhans.removeAt(index);
      _downloadedAdhans.remove(adhanId);
      notifyListeners();

      final prefs = await SharedPreferences.getInstance();
      final list = _customAdhans.map((a) => json.encode(a.toMap())).toList();
      await prefs.setStringList(_keyCustomSounds, list);
      await prefs.setStringList(
        _keyDownloadedAdhans,
        _downloadedAdhans.toList(),
      );
    }
  }

  Future<void> setSelectedAdhanForPrayer(
    String prayerKey,
    String adhanId,
  ) async {
    _selectedPrayerAdhans[prayerKey] = adhanId;
    _settings = _settings.copyWith(
      selectedPrayerAdhans: Map<String, String>.from(_selectedPrayerAdhans),
    );
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_keyPrayerAdhanPrefix$prayerKey', adhanId);
  }

  Future<bool> _downloadFileWithRedirects(
    String url,
    String savePath,
    String adhanId,
  ) async {
    final client = http.Client();
    _activeDownloadClients[adhanId] = client;
    notifyListeners();

    try {
      final response = await client
          .get(Uri.parse(url), headers: {'User-Agent': 'Observant-App/1.0'})
          .timeout(const Duration(seconds: 40));

      if (response.statusCode == 200 && response.bodyBytes.length > 5000) {
        final file = File(savePath);
        await file.writeAsBytes(response.bodyBytes, flush: true);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Download error for $adhanId: $e');
      return false;
    } finally {
      _activeDownloadClients.remove(adhanId);
      client.close();
      notifyListeners();
    }
  }

  Future<bool> togglePlayAdhanPreview(String adhanId) async {
    if (_playingAdhanId == adhanId) {
      await _audioPlayer.stop();
      _playingAdhanId = null;
      notifyListeners();
      return true;
    }

    try {
      await _audioPlayer.stop();
      _playingAdhanId = adhanId;
      notifyListeners();

      final localPath = await getAudioPathForId(adhanId);
      final file = File(localPath);

      if (file.existsSync() && file.lengthSync() > 5000) {
        await _audioPlayer.play(DeviceFileSource(localPath));
        return true;
      }

      final model = _builtInAdhans.firstWhere((a) => a.id == adhanId);
      final success = await _downloadFileWithRedirects(
        model.downloadUrl,
        localPath,
        adhanId,
      );

      if (success && _playingAdhanId == adhanId) {
        _downloadedAdhans.add(adhanId);
        notifyListeners();
        await _audioPlayer.play(DeviceFileSource(localPath));
        return true;
      } else {
        _playingAdhanId = null;
        notifyListeners();
        return false;
      }
    } catch (e) {
      debugPrint('Audio preview error for $adhanId: $e');
      _playingAdhanId = null;
      notifyListeners();
      return false;
    }
  }

  Future<bool> downloadAdhanSound(String adhanId) async {
    final model = _builtInAdhans.firstWhere((a) => a.id == adhanId);
    final localPath = await getAudioPathForId(adhanId);

    final success = await _downloadFileWithRedirects(
      model.downloadUrl,
      localPath,
      adhanId,
    );
    if (success) {
      _downloadedAdhans.add(adhanId);
      notifyListeners();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyDownloadedAdhans,
        _downloadedAdhans.toList(),
      );
      return true;
    }
    return false;
  }

  Future<void> cancelDownload(String adhanId) async {
    final client = _activeDownloadClients[adhanId];
    if (client != null) {
      client.close();
      _activeDownloadClients.remove(adhanId);

      try {
        final localPath = await getAudioPathForId(adhanId);
        final file = File(localPath);
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (_) {}

      notifyListeners();
    }
  }

  Future<void> setPaletteId(int id) async {
    if (_settings.paletteId == id && _customPaletteColor == null) return;
    _settings = _settings.copyWith(paletteId: id);
    _customPaletteColor = null;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyPaletteId, id);
    await prefs.remove(_keyCustomPaletteColor);
  }

  Future<void> setCustomPaletteColor(int value) async {
    if (_customPaletteColor == value) return;
    _customPaletteColor = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyCustomPaletteColor, value);
  }

  Future<void> setLanguage(String code) async {
    if (_languageCode == code) return;
    _languageCode = code;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLanguage, code);
  }

  Future<void> setCalculationMethod(CalculationMethod method) async {
    if (_settings.calculationMethod == method) return;
    _settings = _settings.copyWith(calculationMethod: method);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyMethod, method.name);
  }

  Future<void> setMadhab(Madhab madhab) async {
    if (_settings.madhab == madhab) return;
    _settings = _settings.copyWith(madhab: madhab);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyMadhab, madhab.name);
  }

  Future<void> setPrayerOffset(String prayerKey, int minutes) async {
    _prayerOffsets[prayerKey] = minutes;
    _settings = _settings.copyWith(
      manualPrayerOffsets: Map<String, int>.from(_prayerOffsets),
    );
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_keyOffsetPrefix$prayerKey', minutes);
  }

  Future<void> setIqamahOffset(String prayerKey, int minutes) async {
    _iqamahOffsets[prayerKey] = minutes;
    _settings = _settings.copyWith(
      iqamahDurations: Map<String, int>.from(_iqamahOffsets),
    );
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_keyIqamahOffsetPrefix$prayerKey', minutes);
  }

  Future<void> togglePrayerNotification(
    String prayerKey,
    bool isEnabled,
  ) async {
    _prayerNotifications[prayerKey] = isEnabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_keyNotifPrefix$prayerKey', isEnabled);
  }

  Future<void> toggleIqamahNotification(
    String prayerKey,
    bool isEnabled,
  ) async {
    _iqamahNotifications[prayerKey] = isEnabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_keyIqamahNotifPrefix$prayerKey', isEnabled);
  }

  Future<void> setHijriAdjustment(int days) async {
    if (_settings.hijriOffsetDays == days) return;
    _settings = _settings.copyWith(hijriOffsetDays: days);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyHijriAdj, days);
  }

  Future<void> toggleArabicDigits(bool isArabic) async {
    if (_settings.isArabicDigits == isArabic) return;
    _settings = _settings.copyWith(isArabicDigits: isArabic);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyArabicDigits, isArabic);
  }

  Future<bool> setManualLocation({
    required double latitude,
    required double longitude,
    required String cityName,
    String? cityNameAr,
    String? cityNameEn,
    String? countryName,
    String? countryNameAr,
    String? countryNameEn,
  }) async {
    try {
      final finalCity = cityName;
      final finalCountry =
          countryName ??
          countryNameAr ??
          countryNameEn ??
          _settings.countryName;

      _settings = _settings.copyWith(
        isAutoLocation: false,
        latitude: latitude,
        longitude: longitude,
        cityName: finalCity,
        countryName: finalCountry,
      );

      notifyListeners();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyIsAutoLoc, false);
      await prefs.setDouble(_keyLat, latitude);
      await prefs.setDouble(_keyLng, longitude);
      await prefs.setString(_keyCity, finalCity);
      await prefs.setString(_keyCountry, finalCountry);

      return true;
    } catch (e) {
      debugPrint('Error setting manual location: $e');
      return false;
    }
  }

  Future<bool> fetchAndSetAutoLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) return false;
      }

      if (permission == LocationPermission.deniedForever) return false;

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
        ),
      ).timeout(const Duration(seconds: 12));

      String foundCity = '';
      String foundCountry = '';

      try {
        final Geocoding geocoding = Geocoding();
        final List<Placemark> placemarks = await geocoding
            .placemarkFromCoordinates(position.latitude, position.longitude);

        if (placemarks.isNotEmpty) {
          for (final place in placemarks) {
            final candidates = [
              place.locality,
              place.subLocality,
              place.subAdministrativeArea,
              place.administrativeArea,
              place.name,
            ];

            for (final candidate in candidates) {
              if (candidate != null && candidate.trim().isNotEmpty) {
                final cleaned = _cleanLocationName(candidate);
                if (cleaned.isNotEmpty) {
                  foundCity = cleaned;
                  break;
                }
              }
            }

            if (foundCity.isNotEmpty) {
              foundCountry = place.country ?? '';
              break;
            }
          }
        }
      } catch (geoError) {
        debugPrint('Geocoding lookup error: $geoError');
      }

      final finalCityName = foundCity.isNotEmpty ? foundCity : 'موقعي الحالي';

      _settings = _settings.copyWith(
        isAutoLocation: true,
        latitude: position.latitude,
        longitude: position.longitude,
        cityName: finalCityName,
        countryName: foundCountry,
      );

      notifyListeners();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyIsAutoLoc, true);
      await prefs.setDouble(_keyLat, _settings.latitude);
      await prefs.setDouble(_keyLng, _settings.longitude);
      await prefs.setString(_keyCity, finalCityName);
      await prefs.setString(_keyCountry, _settings.countryName);

      return true;
    } catch (e) {
      debugPrint('Error in auto location fetch: $e');
      return false;
    }
  }

  static String _cleanLocationName(String raw) {
    String out = raw.trim();
    if (out.isEmpty) return '';
    out = out.replaceAll(RegExp(r'\b[A-Za-z0-9]{2,8}\+[A-Za-z0-9]{2,8}\b'), '');
    out = out.replaceAll(RegExp(r'[A-Za-z0-9]+\+[A-Za-z0-9]+'), '');
    out = out.replaceAll(RegExp(r'\b\d{3,8}\b'), '');
    out = out
        .replaceAll(RegExp(r'^[,\s\-\.\u060C]+|[,\s\-\.\u060C]+$'), '')
        .trim();
    if (RegExp(r'^[0-9\s,\-\.\+]+$').hasMatch(out)) return '';
    return out;
  }

  @override
  void dispose() {
    for (final client in _activeDownloadClients.values) {
      client.close();
    }
    _activeDownloadClients.clear();
    _playerCompleteSub?.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }
}
