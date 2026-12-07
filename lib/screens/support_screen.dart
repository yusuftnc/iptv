import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/device_registry.dart';
import '../services/support_service.dart';
import '../utils/logger.dart';

class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key, this.deviceId});

  final String? deviceId;

  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppText.get('supportEmpty'))),
      );
      return;
    }
    setState(() => _sending = true);
    try {
      final deviceId = widget.deviceId ??
          await DeviceRegistry.instance.currentDeviceId();
      debugPrint('Support send deviceId=$deviceId');
      await SupportService.send(message: text, deviceId: deviceId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppText.get('supportSent'))),
      );
      Navigator.pop(context);
    } catch (e, st) {
      debugPrint('E/Support • $e\n$st');
      Log.e('Support', e, st);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppText.get('supportFailed'))),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(AppText.get('support'))),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _controller,
                autofocus: true,
                minLines: 4,
                maxLines: 8,
                maxLength: 2000,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: AppText.get('supportHint'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _sending ? null : _send,
                child: Text(AppText.get('supportSend')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
