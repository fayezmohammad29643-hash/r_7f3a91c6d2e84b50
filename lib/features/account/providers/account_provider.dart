import 'package:flutter/foundation.dart';
import '../../../core/database/local_user_db.dart';
import '../../../core/services/supabase_sync_service.dart';

class AccountProvider with ChangeNotifier {
  UserModel? _user;
  bool _isLoading = true;

  UserModel? get user => _user;
  bool get isLoading => _isLoading;

  String get userName => _user?.name ?? 'مستخدم ملتزم';
  String get userEmail => _user?.email ?? 'user@observant.app';
  AccountProvider() {
    loadUserData();
  }

  Future<void> loadUserData() async {
    _isLoading = true;
    notifyListeners();

    try {
      _user = await LocalUserDB.instance.getUser();
      SupabaseSyncService.instance.syncUserData(_user!);
    } catch (e) {
      debugPrint('AccountProvider loadUserData error: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> updateProfile({required String name, required String email}) async {
    if (_user == null) return;
    try {
      _user = _user!.copyWith(name: name, email: email);
      await LocalUserDB.instance.updateUser(_user!);
      notifyListeners();
      SupabaseSyncService.instance.syncUserData(_user!);
    } catch (e) {
      debugPrint('AccountProvider updateProfile error: $e');
    }
  }
}
