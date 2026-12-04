import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'core.dart';
import 'sound.dart';

/// Used to show a message at the bottom of the screen from anywhere.
final GlobalKey<ScaffoldMessengerState> messengerKey =
    GlobalKey<ScaffoldMessengerState>();

const FirebaseOptions _options = FirebaseOptions(
  apiKey: 'AIzaSyCIgZs4CIxCxBPHiuRBeKHf8Pykt5_kL7A',
  appId: '1:806770273496:android:5324a0313728f26f2abbad',
  messagingSenderId: '806770273496',
  projectId: 'tariq-hussan-grocery',
);

/// Runs when a notification arrives while the app is closed.
/// Android shows the notification itself; we only need Firebase ready.
@pragma('vm:entry-point')
Future<void> _backgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: _options);
}

class Push {
  static bool _ready = false;

  /// Call once at app start (before runApp finishes).
  static Future<void> init() async {
    try {
      await Firebase.initializeApp(options: _options);
      FirebaseMessaging.onBackgroundMessage(_backgroundHandler);

      // App is open on screen: beep + show a message bar.
      FirebaseMessaging.onMessage.listen((m) {
        playBeep();
        final title = m.notification?.title ?? 'New order!';
        final body = m.notification?.body ?? '';
        messengerKey.currentState?.showSnackBar(SnackBar(
          content: Text(body.isEmpty ? title : '$title\n$body'),
          backgroundColor: const Color(0xFFEA580C),
          duration: const Duration(seconds: 6),
        ));
      });

      FirebaseMessaging.instance.onTokenRefresh.listen(_save);
      _ready = true;
    } catch (e) {
      debugPrint('Push init failed: $e');
    }
  }

  /// Call after login (and at start if already logged in).
  static Future<void> register() async {
    if (!_ready) return;
    try {
      await FirebaseMessaging.instance.requestPermission(
          alert: true, badge: true, sound: true);
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) await _save(token);
    } catch (e) {
      debugPrint('Push register failed: $e');
    }
  }

  static Future<void> _save(String token) async {
    try {
      await Api.post('save_fcm', {'fcm_token': token});
    } catch (_) {
      // not logged in yet or no internet: will try again next time
    }
  }
}
