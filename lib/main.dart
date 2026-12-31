// ============================================================================
// FILE: lib/main.dart
// Description: نقطة الانطلاق الرئيسية لتطبيق ملتزم
// وراصد الملاحة المركزي لاستعادة أي شاشة عند الإقلاع
// ============================================================================

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_ffi/sqflite_ffi.dart' as sqflite_ffi;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/theme/app_text_scaler.dart';
import 'core/services/notification_service.dart';
import 'core/services/supabase_sync_service.dart';
import 'features/account/providers/account_provider.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/settings/screens/settings_screen.dart';
import 'features/prayer_times/providers/prayer_provider.dart';
import 'features/qibla/screens/qibla_screen.dart';
import 'features/quran/screens/quran_index_screen.dart';
import 'features/worship/screens/muslim_life_categories_screen.dart';
import 'features/main_navigation/screens/main_navigation_screen.dart';
import 'features/notes/screens/notes_library_screen.dart';
import 'features/notes/services/note_log_service.dart';
import 'features/settings/widgets/schedule_background_image.dart';
import 'core/diagnostics/quran_horizontal_benchmark.dart';

/// راصد الملاحة المركزي: يرصد أي شاشة يفتحها المستخدم ويحفظها ليعود إليها دائماً
class AppRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    NoteLogService.instance.setActiveRoute(
      route.settings.name ?? previousRoute?.settings.name ?? route.runtimeType.toString(),
    );
    _syncRoute(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute != null) {
      NoteLogService.instance.setActiveRoute(
        newRoute.settings.name ?? oldRoute?.settings.name ?? newRoute.runtimeType.toString(),
      );
      _syncRoute(newRoute);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (previousRoute != null) {
      NoteLogService.instance.setActiveRoute(previousRoute.settings.name ?? previousRoute.runtimeType.toString());
      _syncRoute(previousRoute);
    } else {
      NoteLogService.instance.setActiveRoute(null);
      _clearRoute();
    }
  }

  Future<void> _syncRoute(Route<dynamic> route) async {
    final name = route.settings.name;
    if (name != null && name.isNotEmpty && name != '/') {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_active_screen', name);
    } else if (route.isFirst || name == '/') {
      _clearRoute();
    }
  }

  Future<void> _clearRoute() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('last_active_screen');
  }
}

Future<void> _configureAndroidBundledSqlite() async {
  if (!Platform.isAndroid) return;

  // Match sqflite's existing Android location exactly. The engine changes,
  // not the database file or its schema.
  final supportDirectory = await getApplicationSupportDirectory();
  final databasesPath = path.join(
    path.dirname(supportDirectory.path),
    'databases',
  );
  final factory = sqflite_ffi.sqfliteDatabaseFactoryFfi;
  await factory.setDatabasesPath(databasesPath);
  // Both plugins register with ??=. Select FFI before any feature opens DBs.
  sqflite.databaseFactory = factory;
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _configureAndroidBundledSqlite();

  // Initialize bounded, local-only notes diagnostics before feature services.
  await NoteLogService.instance.initialize();
  NoteLogService.instance.installGlobalHandlers();
  NoteLogService.instance.installFrameTimingsObserver();
  NoteLogService.instance.installLifecycleObserver();
  NoteLogService.instance.log(
    level: 'info',
    scope: 'application',
    event: 'notes_diagnostics_ready',
    message: 'The local notes diagnostics service is ready.',
    metadata: {
      'platform': Platform.operatingSystem,
      'detailed_tracing_enabled': NoteLogService.instance.detailedTracingEnabled,
    },
  );


  // 1. قفل اتجاه الشاشة على الوضع العمودي
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // 2. تهيئة خدمة الإشعارات المحلية
  await NotificationService.instance.init();

  // 3. تهيئة خدمة الملف الشخصي الاختيارية
  await SupabaseSyncService.instance.init();

  runApp(const ObservantApp());
}

class ObservantApp extends StatelessWidget {
  const ObservantApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        // 1. مزود الإعدادات العامة والسمات والألوان
        ChangeNotifierProvider(
          create: (_) => SettingsProvider(),
        ),

        // 2. مزود الحساب والملف المحلي (مزامنة الملف الشخصي اختيارية)
        ChangeNotifierProvider(
          create: (_) => AccountProvider(),
        ),

        // 3. مزود مواقيت الصلاة مع ربطه المباشر بمزود الإعدادات
        ChangeNotifierProxyProvider<SettingsProvider, PrayerProvider>(
          create: (_) => PrayerProvider(),
          update: (_, settingsProvider, prayerProvider) {
            prayerProvider ??= PrayerProvider();
            prayerProvider.updateSettings(settingsProvider);

            // إعادة جدولة إشعارات الأذان والإقامة وربط مسارات ملفات الصوت
            if (prayerProvider.todayPrayerTimes != null &&
                !settingsProvider.isLoading) {
              NotificationService.instance.schedulePrayerNotifications(
                settings: settingsProvider.settings,
                prayerNotifs: settingsProvider.prayerNotifications,
                iqamahNotifs: settingsProvider.iqamahNotifications,
                iqamahDelays: settingsProvider.iqamahOffsets,
                settingsProvider: settingsProvider,
              );
            }

            return prayerProvider;
          },
        ),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) {
          final palette = settings.currentPalette;
          final background = settings.appBackgroundColor;
          final onBackground = settings.appBackgroundTextColor;

          return MaterialApp(
            title: 'Observant - ملتزم',
            debugShowCheckedModeBanner: false,

            // راصد الملاحة التلقائي لحفظ آخر شاشة نشطة فوراً
            navigatorObservers: [
              AppRouteObserver(),
            ],

            // توليد وفتح المسارات المسماة بسلاسة
            onGenerateRoute: (routeSettings) {
              switch (routeSettings.name) {
                case '/settings':
                  return MaterialPageRoute(
                    settings: routeSettings,
                    builder: (_) => const SettingsScreen(),
                  );
                case '/qibla':
                  return MaterialPageRoute(
                    settings: routeSettings,
                    builder: (_) => const QiblaScreen(),
                  );
                case '/quran_index':
                  return MaterialPageRoute(
                    settings: routeSettings,
                    builder: (_) => const QuranIndexScreen(),
                  );
                case '/muslim_life':
                  return MaterialPageRoute(
                    settings: routeSettings,
                    builder: (_) => const MuslimLifeCategoriesScreen(),
                  );
                case '/notes':
                  return MaterialPageRoute(
                    settings: routeSettings,
                    builder: (_) => const NotesLibraryScreen(),
                  );
                default:
                  return null;
              }
            },

            // ضبط اللغة وتوافق اتجاه RTL
            locale: Locale(settings.languageCode),
            supportedLocales: const [
              Locale('ar'),
              Locale('en'),
            ],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              FlutterQuillLocalizations.delegate,
            ],

            // الثيم العام المستند إلى الباليت النشط
            theme: ThemeData(
              useMaterial3: true,
              scaffoldBackgroundColor: Colors.transparent,
              colorScheme: ColorScheme.fromSeed(
                seedColor: palette.primary,
                brightness: settings.isAppBackgroundDark ? Brightness.dark : Brightness.light,
                surface: background,
              ).copyWith(
                primary: palette.primary,
                secondary: palette.secondary,
                surface: background,
                onSurface: onBackground,
                primaryContainer: palette.lightContainer,
                onPrimaryContainer: palette.dark,
              ),
              fontFamily: 'PlaypenSansArabic',
              appBarTheme: AppBarTheme(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                foregroundColor: onBackground,
                elevation: 0,
                centerTitle: true,
                titleTextStyle: TextStyle(
                  color: onBackground,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
                iconTheme: IconThemeData(color: onBackground),
              ),
            ),

            themeMode: ThemeMode.light,

            // الخلفية العامة خلف Navigator؛ لذلك تظهر الصورة/اللون في جميع
            // الشاشات والمسارات، ولا ترتبط بشاشة الجدول وحدها.
            builder: (context, child) {
              // احتفظ بمقياس النظام الأصلي للاستثناءات (نص المصحف وبطاقة المهمة)،
              // وطبّق سقفاً مطلقاً قدره 15px على جميع نصوص واجهات التطبيق الأخرى.
              final media = MediaQuery.of(context);
              final platformTextScaler = media.textScaler;
              final cappedMedia = media.copyWith(
                textScaler: CappedAppTextScaler(
                  base: platformTextScaler,
                  maxFontSize: 15.0,
                ),
              );

              return AppTextScalerScope(
                platformTextScaler: platformTextScaler,
                child: MediaQuery(
                  data: cappedMedia,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: background),
                      if (settings.hasAppBackgroundImage)
                        Positioned.fill(
                          child: ScheduleBackgroundImage(
                            path: settings.appBackgroundDisplayPath!,
                            veilColor: background,
                            edit: settings.appBackgroundImageEdit,
                          ),
                        ),
                      if (child != null) child,
                      if (quranHorizontalBenchmarkEnabled)
                        const QuranHorizontalBenchmarkOverlay(),
                    ],
                  ),
                ),
              );
            },

            // الشاشة الرئيسية العامة بشريط التنقل السفلي
            home: const MainNavigationScreen(),
          );
        },
      ),
    );
  }
}
