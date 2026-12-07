import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/firebase_options.dart';
import '../utils/logger.dart';

enum DeviceAccess { allowed, blocked, offline }

class DeviceGate {
  const DeviceGate({
    required this.access,
    this.deviceId = '',
    this.label = '',
  });

  final DeviceAccess access;
  final String deviceId;
  final String label;

  static const allowed = DeviceGate(access: DeviceAccess.allowed);
}

/// Mağaza kurulumları `storeDefault`, diğerleri `manualDefault` okur.
/// Değer yalnızca ilk kayıtta `active` alanına kopyalanır.
class DeviceRegistry {
  DeviceRegistry._();
  static final DeviceRegistry instance = DeviceRegistry._();

  static const _channel = MethodChannel('iptv.device/info');
  static const _storeInstallers = {
    'com.android.vending',
    'com.apple',
  };
  static const _cacheId = 'device_gate_id';
  static const _cacheActive = 'device_gate_active';

  static String installKind(String? installer) {
    if (installer != null && _storeInstallers.contains(installer)) return 'store';
    return 'manual';
  }

  Future<String> currentDeviceId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheId);
      if (cached != null && cached.isNotEmpty) return cached;
    } catch (_) {}
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return '';
    try {
      return (await _describe()).id;
    } catch (_) {
      return '';
    }
  }

  Future<DeviceGate> ensure() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
      return DeviceGate.allowed;
    }

    late final _AndroidDevice device;
    try {
      device = await _describe();
    } catch (e, st) {
      Log.e('DeviceRegistry', e, st);
      return const DeviceGate(access: DeviceAccess.offline);
    }
    if (device.id.isEmpty) {
      return const DeviceGate(access: DeviceAccess.blocked);
    }

    final label = [device.brand, device.model]
        .where((part) => part.isNotEmpty)
        .join(' ');

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      final info = await PackageInfo.fromPlatform();
      final installer = device.installer?.isNotEmpty == true
          ? device.installer
          : info.installerStore;
      final active = await _touch(
        device: device,
        appVersion: '${info.version}+${info.buildNumber}',
        installer: installer,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheId, device.id);
      await prefs.setBool(_cacheActive, active);
      return DeviceGate(
        access: active ? DeviceAccess.allowed : DeviceAccess.blocked,
        deviceId: device.id,
        label: label,
      );
    } catch (e, st) {
      Log.e('DeviceRegistry', e, st);
      return _fromCache(device.id, label);
    }
  }

  Future<DeviceGate> _fromCache(String id, String label) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_cacheId) != id) {
        return DeviceGate(
          access: DeviceAccess.offline,
          deviceId: id,
          label: label,
        );
      }
      final active = prefs.getBool(_cacheActive);
      if (active == null) {
        return DeviceGate(
          access: DeviceAccess.offline,
          deviceId: id,
          label: label,
        );
      }
      return DeviceGate(
        access: active ? DeviceAccess.allowed : DeviceAccess.blocked,
        deviceId: id,
        label: label,
      );
    } catch (_) {
      return DeviceGate(
        access: DeviceAccess.offline,
        deviceId: id,
        label: label,
      );
    }
  }

  Future<bool> _touch({
    required _AndroidDevice device,
    required String appVersion,
    required String? installer,
  }) async {
    final db = FirebaseFirestore.instance;
    final policyRef = db.collection('device_policy').doc('default');
    final deviceRef = db.collection('devices').doc(device.id);
    final kind = installKind(installer);

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await db.runTransaction<bool>((tx) async {
          final policySnap = await tx.get(policyRef);
          if (!policySnap.exists) {
            tx.set(policyRef, const {
              'storeDefault': true,
              'manualDefault': true,
            });
          }
          final policy = policySnap.data();
          final storeDefault = policy?['storeDefault'] as bool? ?? true;
          final manualDefault = policy?['manualDefault'] as bool? ?? true;
          final want = kind == 'store' ? storeDefault : manualDefault;

          final deviceSnap = await tx.get(deviceRef);
          if (!deviceSnap.exists) {
            tx.set(deviceRef, {
              'androidId': device.id,
              'platform': Platform.isIOS ? 'ios' : 'android',
              'active': want,
              'install': kind,
              'installer': installer ?? '',
              'brand': device.brand,
              'model': device.model,
              'sdk': device.sdk,
              'appVersion': appVersion,
              'firstSeen': FieldValue.serverTimestamp(),
              'lastSeen': FieldValue.serverTimestamp(),
            });
            return want;
          }
          tx.update(deviceRef, {
            'lastSeen': FieldValue.serverTimestamp(),
            'brand': device.brand,
            'model': device.model,
            'sdk': device.sdk,
            'appVersion': appVersion,
          });
          return deviceSnap.data()?['active'] != false;
        });
      } on FirebaseException catch (e) {
        if (e.code == 'permission-denied' && attempt == 0) continue;
        rethrow;
      }
    }
    throw StateError('cihaz kaydı yazılamadı');
  }

  Future<_AndroidDevice> _describe() async {
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('describe');
    if (raw == null) {
      throw StateError('cihaz bilgisi boş');
    }
    final installer = raw['installer']?.toString();
    return _AndroidDevice(
      id: raw['id']?.toString() ?? '',
      brand: raw['brand']?.toString() ?? '',
      model: raw['model']?.toString() ?? '',
      sdk: raw['sdk'] is int ? raw['sdk'] as int : int.tryParse('${raw['sdk']}') ?? 0,
      installer: installer == null || installer.isEmpty ? null : installer,
    );
  }
}

class _AndroidDevice {
  const _AndroidDevice({
    required this.id,
    required this.brand,
    required this.model,
    required this.sdk,
    this.installer,
  });

  final String id;
  final String brand;
  final String model;
  final int sdk;
  final String? installer;
}
