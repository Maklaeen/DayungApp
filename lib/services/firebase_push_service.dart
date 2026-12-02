import 'dart:async';

import 'package:capstone_app/services/push_notification_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await PushNotificationService.instance.initialize(
    onTap: (_) {},
    navigatorKey: null,
  );
  await PushNotificationService.instance.handleRemoteMessage(message);
}

class FirebasePushService {
  FirebasePushService._();

  static final FirebasePushService instance = FirebasePushService._();

  static Map<String, dynamic> buildNotificationRecord(RemoteMessage message) {
    final title = message.notification?.title ?? message.data['title'];
    final body = message.notification?.body ?? message.data['body'];
    final id = message.data['id']?.toString();

    return {'id': id, 'title': title, 'body': body, 'data': message.data};
  }

  Future<void> initialize() async {
    if (kIsWeb) {
      return;
    }

    try {
      await Firebase.initializeApp();
      await _requestPermission();

      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      FirebaseMessaging.onMessage.listen((message) async {
        await PushNotificationService.instance.handleRemoteMessage(message);
      });

      FirebaseMessaging.onMessageOpenedApp.listen((message) async {
        await PushNotificationService.instance.handleRemoteMessage(message);
      });

      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        await _saveTokenToSupabase(token);
      } else {
      }

      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        await _saveTokenToSupabase(newToken);
      });
    } catch (error) {
    }
  }

  Future<void> _requestPermission() async {
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
    }
  }

  Future<void> _saveTokenToSupabase(String token) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      return;
    }

    try {
      await Supabase.instance.client.from('profiles').upsert({
        'id': user.id,
        'fcm_token': token,
      });
    } catch (error) {
    }
  }
}
