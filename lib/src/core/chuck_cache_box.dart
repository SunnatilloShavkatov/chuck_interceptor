import 'dart:convert';
import 'dart:io';

import 'package:chuck_interceptor/src/core/chuck_utils.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:path_provider/path_provider.dart';

/// Name of the box Chuck persists calls in. Prefixed so it can't clash with a box of the host app.
const String chuckCacheBoxName = 'chuck_interceptor_calls';

/// Secure storage entry holding the base64 AES key of the cache box.
const String _cacheKeyStorageKey = 'chuck_interceptor_cache_aes_key';

const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

/// Opens Chuck's own cache box, encrypted with AES-256 ([HiveAesCipher]).
///
/// The 256 bit key is generated once with a secure random source and kept in the platform secure storage (Keychain /
/// Keystore), never next to the box. The box lives in its own `chuck` folder under the app support directory and is
/// opened with an explicit path, so the host app's `Hive.init` is neither required nor overridden.
///
/// Fails closed: when the key can't be read or stored the cache stays off (returns `null`) instead of falling back to
/// an unencrypted box. A box that can't be decrypted with the current key (e.g. the key was lost on reinstall) is
/// deleted and recreated empty.
Future<LazyBox<dynamic>?> openChuckCacheBox() async {
  final List<int>? key = await _loadOrCreateKey();
  if (key == null) {
    return null;
  }
  final Directory dir = Directory('${(await getApplicationSupportDirectory()).path}/chuck');
  await dir.create(recursive: true);
  final HiveAesCipher cipher = HiveAesCipher(key);
  try {
    return await Hive.openLazyBox<dynamic>(chuckCacheBoxName, path: dir.path, encryptionCipher: cipher);
  } catch (e) {
    ChuckUtils.log('Chuck cache box is unreadable, recreating it: $e');
    await Hive.deleteBoxFromDisk(chuckCacheBoxName, path: dir.path);
    return Hive.openLazyBox<dynamic>(chuckCacheBoxName, path: dir.path, encryptionCipher: cipher);
  }
}

Future<List<int>?> _loadOrCreateKey() async {
  try {
    final String? stored = await _secureStorage.read(key: _cacheKeyStorageKey);
    if (stored != null) {
      final List<int> key = base64Decode(stored);
      if (key.length == 32) {
        return key;
      }
    }
    final List<int> key = Hive.generateSecureKey();
    await _secureStorage.write(key: _cacheKeyStorageKey, value: base64Encode(key));
    return key;
  } catch (e) {
    // The key itself is never logged.
    ChuckUtils.log('Chuck cache is off: secure storage is unavailable (${e.runtimeType})');
    return null;
  }
}
