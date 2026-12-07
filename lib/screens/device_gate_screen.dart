import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/device_registry.dart';
import 'support_screen.dart';

class DeviceGateScreen extends StatelessWidget {
  const DeviceGateScreen({
    super.key,
    required this.gate,
    this.onRetry,
  });

  final DeviceGate gate;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final blocked = gate.access == DeviceAccess.blocked;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                AppText.get(blocked ? 'deviceClosed' : 'deviceOffline'),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              Text(
                AppText.get(blocked ? 'deviceClosedBody' : 'deviceOfflineBody'),
                textAlign: TextAlign.center,
              ),
              /*
              if (gate.label.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(gate.label, textAlign: TextAlign.center),
              ],
              */
              if (onRetry != null) ...[
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: onRetry,
                  child: Text(AppText.get('deviceRetry')),
                ),
              ],
              if (blocked) ...[
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) =>
                            SupportScreen(deviceId: gate.deviceId),
                      ),
                    );
                  },
                  child: Text(AppText.get('support')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
