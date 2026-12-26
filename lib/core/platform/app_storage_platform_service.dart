import 'package:shared_preferences/shared_preferences.dart';

class AppStoragePlatformService {
  static const String _stateKey = 'state_json';
  static final SharedPreferencesAsync _preferences = SharedPreferencesAsync();

  static Future<String?> load() async {
    try {
      return await _preferences.getString(_stateKey);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> save(String stateJson) async {
    try {
      await _preferences.setString(_stateKey, stateJson);
      return true;
    } catch (_) {
      return false;
    }
  }
}
