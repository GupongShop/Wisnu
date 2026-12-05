import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Notifikasi sistem Android lewat MethodChannel (lihat MainActivity.kt).
class Notifier {
  static const _ch = MethodChannel('codeglass/notify');
  static int _id = 100;

  static Future<void> requestPermission() async {
    if (!Platform.isAndroid) return;
    try {
      final st = await Permission.notification.status;
      if (!st.isGranted) await Permission.notification.request();
    } catch (_) {}
  }

  static Future<void> show(String title, String body) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('show', {'title': title, 'body': body, 'id': _id++});
    } catch (_) {}
  }
}
