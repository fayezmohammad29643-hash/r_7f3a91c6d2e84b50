import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../constants/app_colors.dart';
import '../database/city_database_service.dart';
import '../../features/settings/providers/settings_provider.dart';
import '../../features/prayer_times/providers/prayer_provider.dart';

class ManualLocationDialog extends StatefulWidget {
  const ManualLocationDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ManualLocationDialog(),
    );
  }

  @override
  State<ManualLocationDialog> createState() => _ManualLocationDialogState();
}

class _ManualLocationDialogState extends State<ManualLocationDialog> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounceTimer;

  bool _isLoading = true;
  bool _isSaving = false;

  // إدارة المراحل الثلاث:
  // المرحلة 1: _selectedCountry == null
  // المرحلة 2: _selectedCountry != null && _selectedState == null
  // المرحلة 3: _selectedState != null
  CountryItem? _selectedCountry;
  StateLocation? _selectedState;

  List<CountryItem> _allCountries = [];
  List<CountryItem> _filteredCountries = [];

  List<StateLocation> _allStates = [];
  List<StateLocation> _filteredStates = [];

  List<CityLocation> _allCities = [];
  List<CityLocation> _filteredCities = [];

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadCountries();
  }

  Future<void> _loadCountries() async {
    setState(() => _isLoading = true);
    final lang = context.read<SettingsProvider>().languageCode;
    try {
      final countries = await CityDatabaseService.getCountries(language: lang);
      if (mounted) {
        setState(() {
          _allCountries = countries;
          _filteredCountries = countries;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onSearchChanged() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      final query = _searchController.text.trim().toLowerCase();
      final lang = context.read<SettingsProvider>().languageCode;
      if (!mounted) return;

      setState(() {
        if (_selectedCountry == null) {
          // فلترة المرحلة 1: الدول
          if (query.isEmpty) {
            _filteredCountries = _allCountries;
          } else {
            _filteredCountries = _allCountries.where((c) {
              return c.localizedName(lang).toLowerCase().contains(query) ||
                  c.nameEn.toLowerCase().contains(query) ||
                  c.nameAr.toLowerCase().contains(query);
            }).toList();
          }
        } else if (_selectedState == null) {
          // فلترة المرحلة 2: المحافظات
          if (query.isEmpty) {
            _filteredStates = _allStates;
          } else {
            _filteredStates = _allStates.where((s) {
              return s.localizedName(lang).toLowerCase().contains(query) ||
                  s.nameEn.toLowerCase().contains(query) ||
                  s.nameAr.toLowerCase().contains(query);
            }).toList();
          }
        } else {
          // فلترة المرحلة 3: المناطق
          if (query.isEmpty) {
            _filteredCities = _allCities;
          } else {
            _filteredCities = _allCities.where((city) {
              return city.localizedName(lang).toLowerCase().contains(query) ||
                  city.nameEn.toLowerCase().contains(query) ||
                  city.nameAr.toLowerCase().contains(query);
            }).toList();
          }
        }
      });
    });
  }

  // الانتقال إلى المرحلة 2 (المحافظات)
  Future<void> _onCountryTapped(CountryItem country) async {
    final lang = context.read<SettingsProvider>().languageCode;
    setState(() {
      _selectedCountry = country;
      _selectedState = null;
      _searchController.clear();
      _isLoading = true;
    });

    try {
      final states = await CityDatabaseService.getStatesByCountry(country.code, language: lang);
      if (mounted) {
        setState(() {
          _allStates = states;
          _filteredStates = states;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // الانتقال إلى المرحلة 3 (المناطق)
  Future<void> _onStateTapped(StateLocation state) async {
    final lang = context.read<SettingsProvider>().languageCode;
    setState(() {
      _selectedState = state;
      _searchController.clear();
      _isLoading = true;
    });

    try {
      final cities = await CityDatabaseService.getCitiesByState(state.id, language: lang);
      if (mounted) {
        setState(() {
          _allCities = cities;
          _filteredCities = cities;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _goBack() {
    setState(() {
      _searchController.clear();
      if (_selectedState != null) {
        // الرجوع من المرحلة 3 للمرحلة 2
        _selectedState = null;
        _filteredStates = _allStates;
      } else if (_selectedCountry != null) {
        // الرجوع من المرحلة 2 للمرحلة 1
        _selectedCountry = null;
        _filteredCountries = _allCountries;
      }
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final lang = settings.languageCode;
    final isAr = lang == 'ar';

    final int currentStep = _selectedCountry == null
        ? 1
        : (_selectedState == null ? 2 : 3);

    String titleText;
    String hintText;

    if (currentStep == 1) {
      titleText = isAr ? 'تحديد الدولة (1/3)' : 'Select Country (1/3)';
      hintText = isAr ? 'ابحث عن اسم الدولة...' : 'Search country...';
    } else if (currentStep == 2) {
      final countryName = _selectedCountry!.localizedName(lang);
      titleText = isAr ? 'محافظات $countryName (2/3)' : 'States in $countryName (2/3)';
      hintText = isAr ? 'ابحث عن المحافظة أو الولاية...' : 'Search state/province...';
    } else {
      titleText = isAr ? 'اختر منطقتك أو أقرب مكان لها' : 'Choose region or nearest area';
      hintText = isAr ? 'ابحث عن بلدتك أو منطقتك...' : 'Search city or town...';
    }

    return Material(
      color: Colors.white,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: Container(
          height: MediaQuery.of(context).size.height * 0.85,
          padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 12.0),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppColors.borderLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // شريط العنوان وأزرار الرجوع
                  Row(
                    children: [
                      if (currentStep > 1)
                        IconButton(
                          icon: Icon(
                            isAr ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
                            color: AppColors.textSecondary,
                            size: 22,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: _goBack,
                        ),
                      if (currentStep > 1) const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          titleText,
                          style: TextStyle(
                            fontSize: currentStep == 3 ? 15.5 : 17,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: AppColors.textSecondary, size: 22),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  // شريط البحث المخصص لكل مرحلة
                  TextField(
                    controller: _searchController,
                    enabled: !_isSaving,
                    style: const TextStyle(fontSize: 14),
                    decoration: InputDecoration(
                      hintText: hintText,
                      hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                      prefixIcon: Icon(Icons.search, color: palette.primary, size: 20),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, color: AppColors.textSecondary, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged();
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFFF1F5F9),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                  ),

                  const SizedBox(height: 10),
                  const Divider(height: 1, color: AppColors.borderLight),

                  // عرض القوائم العامة حسب المرحلة
                  if (_isLoading)
                    Expanded(child: Center(child: CircularProgressIndicator(color: AppColors.textSecondary)))
                  else if (currentStep == 1)
                    // المرحلة 1: الدول
                    Expanded(
                      child: _filteredCountries.isEmpty
                          ? Center(
                              child: Text(
                                isAr ? 'لا توجد دولة مطابقة للبحث' : 'No matching country',
                                style: const TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: _filteredCountries.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF8FAFC)),
                              itemBuilder: (context, index) {
                                final country = _filteredCountries[index];
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  leading: Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: AppColors.borderLight.withValues(alpha: 0.45),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(Icons.public_rounded, color: palette.primary, size: 20),
                                  ),
                                  title: Text(
                                    country.localizedName(lang),
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  trailing: Icon(
                                    isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                                    color: AppColors.textSecondary,
                                    size: 22,
                                  ),
                                  onTap: () => _onCountryTapped(country),
                                );
                              },
                            ),
                    )
                  else if (currentStep == 2)
                    // المرحلة 2: المحافظات
                    Expanded(
                      child: _filteredStates.isEmpty
                          ? Center(
                              child: Text(
                                isAr ? 'لا توجد محافظة مطابقة' : 'No matching state',
                                style: const TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: _filteredStates.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF8FAFC)),
                              itemBuilder: (context, index) {
                                final state = _filteredStates[index];
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  leading: Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: AppColors.borderLight.withValues(alpha: 0.45),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(Icons.map_outlined, color: palette.primary, size: 20),
                                  ),
                                  title: Text(
                                    state.localizedName(lang),
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  trailing: Icon(
                                    isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                                    color: AppColors.textSecondary,
                                    size: 22,
                                  ),
                                  onTap: () => _onStateTapped(state),
                                );
                              },
                            ),
                    )
                  else
                    // المرحلة 3: المناطق والبلدات
                    Expanded(
                      child: _filteredCities.isEmpty
                          ? Center(
                              child: Text(
                                isAr ? 'لم يتم العثور على منطقة مطابقة' : 'No matching region',
                                style: const TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: _filteredCities.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF8FAFC)),
                              itemBuilder: (context, index) {
                                final city = _filteredCities[index];
                                final cityName = city.localizedName(lang);
                                final isCurrent = city.nameAr == settings.cityName || city.nameEn == settings.cityName;

                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  leading: Icon(
                                    Icons.location_on_rounded,
                                    color: isCurrent ? palette.primary : AppColors.textMuted,
                                    size: 22,
                                  ),
                                  title: Text(
                                    cityName,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${city.localizedCountry(lang)} (${_selectedState?.localizedName(lang) ?? ""})',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                  trailing: isCurrent
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: AppColors.borderLight.withValues(alpha: 0.45),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            isAr ? 'الموقع الحالي' : 'Current',
                                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.textSecondary),
                                          ),
                                        )
                                      : null,
                                  onTap: _isSaving ? null : () => _selectCity(city, lang),
                                );
                              },
                            ),
                    ),
                ],
              ),

              if (_isSaving)
                Positioned.fill(
                  child: Container(
                    color: Colors.white.withValues(alpha: 0.85),
                    alignment: Alignment.center,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: AppColors.textSecondary),
                        const SizedBox(height: 12),
                        Text(
                          isAr ? 'جارٍ ضبط وتحديث الموقع...' : 'Setting location...',
                          style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _selectCity(CityLocation city, String lang) async {
    setState(() => _isSaving = true);

    final settings = context.read<SettingsProvider>();
    final prayerProvider = context.read<PrayerProvider>();

    try {
      await settings.setManualLocation(
        cityName: city.localizedName(lang),
        cityNameAr: city.nameAr,
        cityNameEn: city.nameEn,
        countryName: city.localizedCountry(lang),
        countryNameAr: city.countryAr,
        countryNameEn: city.countryEn,
        latitude: city.latitude,
        longitude: city.longitude,
      );

      prayerProvider.recalculateAll();

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل حفظ الموقع: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}
