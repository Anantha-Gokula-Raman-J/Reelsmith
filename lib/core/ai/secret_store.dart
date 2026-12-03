/// API keys live only in OS secure storage (Android Keystore-backed
/// encrypted preferences, Windows Credential Manager), never in
/// settings.json and never in logs. Any storage failure reads as "no key".
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'providers.dart';

abstract class SecretStore {
  /// Null when missing or unreadable.
  Future<String?> read(String key);

  /// False when the value could not be stored.
  Future<bool> write(String key, String value);

  Future<bool> delete(String key);

  /// Storage key of [mode]'s API key.
  static String apiKeyName(AiMode mode) => 'reelsmith.ai.key.${mode.name}';
}

/// In-memory store for tests (and a fallback when secure storage is absent).
class MemorySecretStore implements SecretStore {
  MemorySecretStore([Map<String, String>? initial]) : _values = {...?initial};
  final Map<String, String> _values;

  /// When true every call fails like a broken keystore.
  bool failing = false;

  @override
  Future<String?> read(String key) async => failing ? null : _values[key];

  @override
  Future<bool> write(String key, String value) async {
    if (failing) return false;
    _values[key] = value;
    return true;
  }

  @override
  Future<bool> delete(String key) async {
    if (failing) return false;
    _values.remove(key);
    return true;
  }

  bool containsKey(String key) => _values.containsKey(key);
}

/// [SecretStore] over `flutter_secure_storage` (BSD-3-Clause).
class SecureSecretStore implements SecretStore {
  SecureSecretStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      final v = await _storage.read(key: key);
      return v == null || v.trim().isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> delete(String key) async {
    try {
      await _storage.delete(key: key);
      return true;
    } catch (_) {
      return false;
    }
  }
}
