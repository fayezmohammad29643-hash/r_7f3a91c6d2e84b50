import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/app_constants.dart';
import '../database/local_user_db.dart';

/// Optional Supabase bootstrap for account-profile data only.
/// Note content and attachments are always stored locally and are never synced.
class SupabaseSyncService {
  SupabaseSyncService._();
  static final SupabaseSyncService instance = SupabaseSyncService._();

  static const String supabaseUrl = AppConstants.supabaseUrl;
  static const String supabaseAnonKey = AppConstants.supabaseAnonKey;

  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;

  /// Initializes the optional profile service. Notes do not use Supabase.
  Future<void> init() async {
    if (_isInitialized) return;

    if (supabaseUrl.contains('YOUR_PROJECT_REF') ||
        supabaseAnonKey.contains('your-anon-key')) {
      debugPrint(
        'SupabaseSyncService: Supabase credentials are not configured; profile sync is disabled.',
      );
      return;
    }

    try {
      await Supabase.initialize(
        url: supabaseUrl,
        publishableKey: supabaseAnonKey,
      );
      _isInitialized = true;
      debugPrint('SupabaseSyncService: Supabase initialized.');
    } catch (error) {
      debugPrint(
        'SupabaseSyncService initialization failed; continuing in local mode: $error',
      );
    }
  }

  /// Synchronizes the optional local profile when a Supabase session exists.
  Future<bool> syncUserData(UserModel localUser) async {
    if (!_isInitialized) return false;

    try {
      final client = Supabase.instance.client;
      await client.from('user_accounts').upsert({
        'id': localUser.id,
        'name': localUser.name,
        'email': localUser.email,
        'avatar_url': localUser.avatarUrl,
        'updated_at': localUser.updatedAt,
      });
      debugPrint('SupabaseSyncService: User profile synced.');
      return true;
    } catch (error) {
      debugPrint('SupabaseSyncService profile sync deferred: $error');
      return false;
    }
  }
}
