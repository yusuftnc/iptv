import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';

import '../config/firebase_options.dart';

class SupportService {
  SupportService._();

  static Future<void> send({
    required String message,
    required String deviceId,
  }) async {
    final text = message.trim();
    if (text.isEmpty) {
      throw ArgumentError('empty');
    }
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    await FirebaseFirestore.instance.collection('supports').add({
      'message': text,
      'deviceId': deviceId,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }
}
