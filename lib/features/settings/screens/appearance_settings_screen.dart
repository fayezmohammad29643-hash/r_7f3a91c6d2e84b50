import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/app_text_scaler.dart';
import '../providers/settings_provider.dart';
import '../widgets/schedule_background_image.dart';
import 'schedule_background_editor_screen.dart';
import 'schedule_experience_settings_content.dart';

class AppearanceSettingsScreen extends StatelessWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        title: Text(
          isAr ? 'المظهر' : 'Appearance',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w500,
            color: settings.appBackgroundTextColor,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          _section(isAr ? 'الخلفية' : 'Background', const _BackgroundOptions()),
          _section(
            isAr ? 'لون السمة' : 'Theme color',
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  for (final item in AppColors.palettes)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 5),
                      child: GestureDetector(
                        onTap: () => settings.setPaletteId(item.id),
                        child: SizedBox(
                          width: 52,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: item.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: item.id == settings.currentPaletteId
                                        ? AppColors.textPrimary
                                        : Colors.transparent,
                                    width: 2,
                                  ),
                                ),
                                child: item.id == settings.currentPaletteId
                                    ? const Icon(
                                        Icons.check,
                                        color: Colors.white,
                                        size: 19,
                                      )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 4),
                    child: Tooltip(
                      message: isAr
                          ? 'تخصيص لون السمة'
                          : 'Customize theme color',
                      child: InkWell(
                        onTap: () =>
                            _showThemeColorPicker(context, settings, isAr),
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 52,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color:
                                      settings.customPaletteColor ??
                                      palette.lightContainer,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: settings.currentPaletteId == -1
                                        ? AppColors.textPrimary
                                        : palette.primary.withValues(
                                            alpha: .55,
                                          ),
                                    width: settings.currentPaletteId == -1
                                        ? 2
                                        : 1,
                                  ),
                                ),
                                child: settings.currentPaletteId == -1
                                    ? const Icon(
                                        Icons.check,
                                        color: Colors.white,
                                        size: 19,
                                      )
                                    : Icon(
                                        Icons.palette_outlined,
                                        color: palette.primary,
                                        size: 21,
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _section(
            isAr ? 'نمط الأرقام' : 'Number style',
            Row(
              children: [
                _choice(
                  isAr ? '١٢٣٤٥' : 'Arabic ١٢٣',
                  settings.isArabicDigits,
                  () => settings.toggleArabicDigits(true),
                  palette.primary,
                ),
                const SizedBox(width: 8),
                _choice(
                  '12345',
                  !settings.isArabicDigits,
                  () => settings.toggleArabicDigits(false),
                  palette.primary,
                ),
              ],
            ),
          ),
          _section(
            isAr ? 'حجم نصوص المهام' : 'Task text size',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: AppTextScalerScope.platformOf(context),
                  ),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isAr ? 'مراجعة خطة الأسبوع' : 'Review weekly plan',
                          style: TextStyle(
                            fontSize: 13.5 * settings.taskTextScale,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isAr
                              ? 'مراجعة التفاصيل والموعد المحدد للمهمة'
                              : 'Review task details and scheduled time',
                          style: TextStyle(
                            fontSize: 11.5 * settings.taskTextScale,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          isAr
                              ? '٩:٠٠ ص – ١٠:٠٠ ص   •   مهم وغير عاجل'
                              : '9:00 AM – 10:00 AM   •   Important',
                          style: TextStyle(
                            fontSize: 10.5 * settings.taskTextScale,
                            color: palette.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      isAr ? 'أصغر' : 'Smaller',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        min: .85,
                        max: 1.2,
                        divisions: 7,
                        value: settings.taskTextScale,
                        activeColor: palette.primary,
                        onChanged: settings.setTaskTextScale,
                      ),
                    ),
                    Text(
                      isAr ? 'أكبر' : 'Larger',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const ScheduleExperienceSettingsContent(),
        ],
      ),
    );
  }

  static Widget _section(String title, Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );

  static Widget _choice(
    String label,
    bool selected,
    VoidCallback onTap,
    Color color,
  ) => Expanded(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: .08) : Colors.white,
          border: Border.all(color: selected ? color : AppColors.borderLight),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? color : AppColors.textSecondary,
          ),
        ),
      ),
    ),
  );

  static Future<void> _showThemeColorPicker(
    BuildContext context,
    SettingsProvider settings,
    bool isAr,
  ) async {
    final initialColor =
        settings.customPaletteColor ?? settings.currentPalette.primary;
    final initial = HSVColor.fromColor(initialColor);
    var hue = initial.hue;
    var saturation = initial.saturation;
    var value = initial.value;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final selected = HSVColor.fromAHSV(
            1,
            hue,
            saturation,
            value,
          ).toColor();
          return AlertDialog(
            title: Text(isAr ? 'تخصيص لون السمة' : 'Customize theme color'),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 54,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: selected,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                  ),
                  _colorSlider(
                    isAr ? 'درجة اللون' : 'Hue',
                    hue,
                    0,
                    360,
                    (v) => setDialogState(() => hue = v),
                    palette: settings.currentPalette.primary,
                  ),
                  _colorSlider(
                    isAr ? 'التشبع' : 'Saturation',
                    saturation,
                    0,
                    1,
                    (v) => setDialogState(() => saturation = v),
                    palette: settings.currentPalette.primary,
                  ),
                  _colorSlider(
                    isAr ? 'الإضاءة' : 'Brightness',
                    value,
                    .08,
                    1,
                    (v) => setDialogState(() => value = v),
                    palette: settings.currentPalette.primary,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(isAr ? 'إلغاء' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  settings.setCustomPaletteColor(selected.toARGB32());
                  Navigator.pop(dialogContext);
                },
                child: Text(isAr ? 'تطبيق' : 'Apply'),
              ),
            ],
          );
        },
      ),
    );
  }

  static Widget _colorSlider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged, {
    required Color palette,
  }) => Row(
    children: [
      SizedBox(
        width: 74,
        child: Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      ),
      Expanded(
        child: Slider(
          min: min,
          max: max,
          value: value.clamp(min, max).toDouble(),
          onChanged: onChanged,
          activeColor: palette,
        ),
      ),
    ],
  );
}

class _BackgroundOptions extends StatefulWidget {
  const _BackgroundOptions();

  @override
  State<_BackgroundOptions> createState() => _BackgroundOptionsState();
}

class _BackgroundOptionsState extends State<_BackgroundOptions> {
  static const _presets = <(String, String, Color)>[
    ('أبيض', 'White', Colors.white),
    ('ثلجي', 'Snow', Color(0xFFF4F8FC)),
    ('هادئ', 'Soft', Color(0xFFF6F8F6)),
    ('عاجي', 'Ivory', Color(0xFFFFF8EF)),
    ('صنوبري فاتح', 'Soft pine', Color(0xFFE2EFE7)),
    ('أزرق فاتح', 'Pale blue', Color(0xFFEBF1F7)),
    ('وردي هادئ', 'Soft rose', Color(0xFFF7ECEF)),
    ('زيتوني فاتح', 'Pale olive', Color(0xFFEDF3EC)),
    ('بنفسجي هادئ', 'Soft mauve', Color(0xFFF3EDF2)),
    ('رمادي هادئ', 'Soft grey', Color(0xFFEEF2F6)),
    ('أخضر حجري', 'Stone sage', Color(0xFFEDF1EC)),
  ];

  static const double _tileWidth = 82;
  static const double _tileHeight = 112;

  bool _busy = false;
  final Set<String> _selectedPaths = {};

  Future<void> _pickImage() async {
    if (_busy) return;
    setState(() => _busy = true);
    final settings = context.read<SettingsProvider>();
    final path = await settings.selectScheduleBackgroundImage();
    if (!mounted) return;
    setState(() => _busy = false);
    if (path == null) return;
    await _openEditor(
      path: path,
      isExisting: false,
      initialEdit: const ScheduleBackgroundEdit(),
      hasBaked: false,
    );
  }

  Future<void> _openEditor({
    required String path,
    required bool isExisting,
    required ScheduleBackgroundEdit initialEdit,
    required bool hasBaked,
  }) async {
    if (_busy) return;
    final settings = context.read<SettingsProvider>();
    final isAr = settings.languageCode == 'ar';
    setState(() => _busy = true);
    final applied = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ScheduleBackgroundEditorScreen(
          imagePath: path,
          isArabic: isAr,
          accentColor: settings.currentPalette.primary,
          veilColor: settings.appBackgroundColor,
          isExisting: isExisting,
          hasBaked: hasBaked,
          initialEdit: initialEdit,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (applied == true) {
      setState(_selectedPaths.clear);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr ? 'تم حفظ صورة الخلفية' : 'Background image saved',
          ),
        ),
      );
    }
  }

  void _toggleSelection(String path) {
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
      } else {
        _selectedPaths.add(path);
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedPaths.isEmpty) return;
    final settings = context.read<SettingsProvider>();
    final isAr = settings.languageCode == 'ar';
    final count = _selectedPaths.length;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isAr ? 'حذف الصور المحددة؟' : 'Delete selected images?'),
        content: Text(
          isAr
              ? 'سيتم حذف $count من صور الخلفية.'
              : '$count background image(s) will be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(isAr ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorRed),
            child: Text(isAr ? 'حذف' : 'Delete'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    final paths = _selectedPaths.toList();
    setState(_selectedPaths.clear);
    await settings.removeBackgroundImages(paths);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isAr = settings.languageCode == 'ar';
    final accent = settings.currentPalette.primary;
    final images = settings.appBackgroundImages;
    final selecting = _selectedPaths.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (selecting) ...[
          Row(
            children: [
              Text(
                isAr
                    ? 'تم تحديد ${_selectedPaths.length}'
                    : '${_selectedPaths.length} selected',
                style: TextStyle(
                  fontSize: 12,
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: isAr ? 'حذف الصور المحددة' : 'Delete selected images',
                onPressed: _deleteSelected,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.errorRed,
                ),
              ),
              IconButton(
                tooltip: isAr ? 'إلغاء التحديد' : 'Cancel selection',
                onPressed: () => setState(_selectedPaths.clear),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: isAr,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              for (final preset in _presets)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: Tooltip(
                    message: isAr ? preset.$1 : preset.$2,
                    child: _tile(
                      accent: accent,
                      selected:
                          !settings.hasAppBackgroundImage &&
                          settings.appBackgroundColor.toARGB32() ==
                              preset.$3.toARGB32(),
                      showSelection: preset.$3 != Colors.white,
                      child: ColoredBox(color: preset.$3),
                      onTap: () =>
                          settings.setAppBackgroundColor(preset.$3.toARGB32()),
                    ),
                  ),
                ),
              for (final image in images)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: Tooltip(
                    message: isAr
                        ? 'صورة خلفية مضافة'
                        : 'Added background image',
                    child: InkWell(
                      onTap: _busy
                          ? null
                          : () {
                              if (selecting) {
                                _toggleSelection(image.path);
                              } else {
                                _openEditor(
                                  path: image.path,
                                  isExisting: true,
                                  initialEdit: image.edit,
                                  hasBaked: image.bakedPath != null,
                                );
                              }
                            },
                      onLongPress: () => _toggleSelection(image.path),
                      borderRadius: BorderRadius.circular(13),
                      child: _tileBody(
                        accent: accent,
                        selected: _selectedPaths.contains(image.path),
                        active: settings.appBackgroundImagePath == image.path,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ScheduleBackgroundImage(
                              path: image.displayPath,
                              veilColor: settings.appBackgroundColor,
                              edit: image.edit,
                            ),
                            if (_selectedPaths.contains(image.path))
                              ColoredBox(color: accent.withValues(alpha: .24)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 2),
                child: Tooltip(
                  message: isAr
                      ? 'إضافة صورة للخلفية'
                      : 'Add a background image',
                  child: _tile(
                    accent: accent,
                    selected: false,
                    onTap: _busy ? null : _pickImage,
                    child: Center(
                      child: _busy
                          ? SizedBox(
                              width: 27,
                              height: 27,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: accent,
                              ),
                            )
                          : Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 31,
                              color: accent,
                            ),
                    ),
                    isAdd: true,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (images.isNotEmpty && !selecting) ...[
          const SizedBox(height: 6),
          Text(
            isAr ? 'اضغط على الصورة لتعديلها، واضغط مطولًا لتحديدها وحذفها.' : 'Tap an image to edit it, or long-press to select it for deletion.',
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }

  Widget _tile({
    required Color accent,
    required bool selected,
    required Widget child,
    VoidCallback? onTap,
    bool isAdd = false,
    bool showSelection = true,
  }) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(13),
    child: _tileBody(
      accent: accent,
      selected: selected,
      showSelection: showSelection,
      isAdd: isAdd,
      child: child,
    ),
  );

  Widget _tileBody({
    required Color accent,
    required bool selected,
    required Widget child,
    bool active = false,
    bool isAdd = false,
    bool showSelection = true,
  }) => Container(
    width: _tileWidth,
    height: _tileHeight,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: isAdd ? accent.withValues(alpha: .05) : Colors.white,
      borderRadius: BorderRadius.circular(13),
      border: Border.all(
        color: showSelection && (selected || active)
            ? accent
            : AppColors.borderLight,
        width: showSelection && (selected || active) ? 2.2 : 1,
      ),
    ),
    child: Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (showSelection && (selected || active))
          PositionedDirectional(
            end: 5,
            top: 5,
            child: Container(
              width: 23,
              height: 23,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: Icon(
                selected ? Icons.check_rounded : Icons.done_rounded,
                size: 15,
                color: Colors.white,
              ),
            ),
          ),
      ],
    ),
  );
}
