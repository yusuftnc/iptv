import 'package:flutter_test/flutter_test.dart';
import 'package:sutu_player/services/device_registry.dart';

void main() {
  test('Play kurulum store, diğerleri manual', () {
    expect(DeviceRegistry.installKind('com.android.vending'), 'store');
    expect(DeviceRegistry.installKind(null), 'manual');
    expect(DeviceRegistry.installKind(''), 'manual');
    expect(DeviceRegistry.installKind('com.android.shell'), 'manual');
    expect(
      DeviceRegistry.installKind('com.google.android.packageinstaller'),
      'manual',
    );
    expect(DeviceRegistry.installKind('com.apple'), 'store');
    expect(DeviceRegistry.installKind('com.apple.testflight'), 'manual');
    expect(DeviceRegistry.installKind('com.apple.simulator'), 'manual');
    expect(DeviceRegistry.installKind('com.apple.developer'), 'manual');
  });
}
