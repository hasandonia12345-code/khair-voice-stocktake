import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureSecretStore implements SecretStore {
  final FlutterSecureStorage _storage;

  SecureSecretStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemorySecretStore implements SecretStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

/// Safely migrates a secret key from SharedPreferences into [secretStore] once.
/// Deletes the plaintext SharedPreferences entry ONLY after verifying that the
/// value reads back identically from [secretStore].
Future<String> loadOrMigrateSecret({
  required SecretStore secretStore,
  required SharedPreferences prefs,
  required String key,
}) async {
  try {
    final existingSecure = (await secretStore.read(key))?.trim();
    if (existingSecure != null && existingSecure.isNotEmpty) {
      if (prefs.containsKey(key)) {
        await prefs.remove(key);
      }
      return existingSecure;
    }

    final legacyPlain = (prefs.getString(key) ?? '').trim();
    if (legacyPlain.isEmpty) return '';

    await secretStore.write(key, legacyPlain);
    final verified = (await secretStore.read(key))?.trim();
    if (verified == legacyPlain) {
      await prefs.remove(key);
      return verified!;
    }
    return legacyPlain;
  } catch (_) {
    return (prefs.getString(key) ?? '').trim();
  }
}
