import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/logger.dart';

/// Son başarılı katalog cevapları (kategoriler, listeler, dizi/film detayı,
/// M3U metni). İnternet yokken ekranlar bunlardan dolar.
///
/// Diskte gzip + AES-GCM; anahtar cihaza özel, güvenli depoda.
class CatalogStore {
  CatalogStore._();
  static final CatalogStore instance = CatalogStore._();

  static const _keyName = 'catalog_store_key_v1';
  static const _secure = FlutterSecureStorage();

  List<int>? _key;
  Directory? _root;

  bool get _supported => !kIsWeb;

  /// Sunucu + kullanıcı başına ayrı klasör; şifre değişse de katalog aynı kalır.
  static String profileFor(String serverUrl, String username) =>
      sha256.convert(utf8.encode('$serverUrl|$username')).toString();

  static const m3uProfile = 'm3u';

  Future<List<int>> _secretKey() async {
    final cached = _key;
    if (cached != null) return cached;
    final stored = await _secure.read(key: _keyName);
    if (stored != null && stored.isNotEmpty) {
      return _key = base64Decode(stored);
    }
    final random = Random.secure();
    final fresh = List<int>.generate(32, (_) => random.nextInt(256));
    await _secure.write(key: _keyName, value: base64Encode(fresh));
    return _key = fresh;
  }

  Future<File> _file(String profile, String key) async {
    final root = _root ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/catalog',
    );
    final name = sha256.convert(utf8.encode(key)).toString();
    return File('${root.path}/$profile/$name.bin');
  }

  Future<void> save(String profile, String key, Object? data) async {
    if (!_supported || data == null) return;
    try {
      final secret = await _secretKey();
      final path = (await _file(profile, key)).path;
      await Isolate.run(() => _write(path, secret, data));
    } catch (e) {
      Log.d('Catalog', 'save $key: $e');
    }
  }

  Future<Object?> load(String profile, String key) async {
    if (!_supported) return null;
    try {
      final file = await _file(profile, key);
      if (!await file.exists()) return null;
      final secret = await _secretKey();
      final path = file.path;
      return await Isolate.run(() => _read(path, secret));
    } catch (e) {
      Log.d('Catalog', 'load $key: $e');
      return null;
    }
  }

  /// Bu profil için en az bir kayıt var mı (çevrimdışı açılış kararı).
  Future<bool> hasAny(String profile) async {
    if (!_supported) return false;
    try {
      final dir = (await _file(profile, '_')).parent;
      if (!await dir.exists()) return false;
      return await dir.list().any((e) => e.path.endsWith('.bin'));
    } catch (_) {
      return false;
    }
  }

  Future<void> remove(String profile, String key) async {
    if (!_supported) return;
    try {
      final file = await _file(profile, key);
      if (await file.exists()) await file.delete();
    } catch (e) {
      Log.d('Catalog', 'remove $key: $e');
    }
  }

  Future<void> deleteProfile(String profile) async {
    if (!_supported) return;
    try {
      final dir = (await _file(profile, '_')).parent;
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      Log.d('Catalog', 'delete $profile: $e');
    }
  }

  static Future<void> _write(String path, List<int> secret, Object data) async {
    final packed = gzip.encode(utf8.encode(jsonEncode(data)));
    final box = await AesGcm.with256bits().encrypt(
      packed,
      secretKey: SecretKey(secret),
    );
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsBytes(box.concatenation(), flush: true);
    await tmp.rename(path);
  }

  static Future<Object?> _read(String path, List<int> secret) async {
    final algorithm = AesGcm.with256bits();
    final box = SecretBox.fromConcatenation(
      await File(path).readAsBytes(),
      nonceLength: algorithm.nonceLength,
      macLength: algorithm.macAlgorithm.macLength,
    );
    final packed = await algorithm.decrypt(box, secretKey: SecretKey(secret));
    return jsonDecode(utf8.decode(gzip.decode(packed)));
  }
}
