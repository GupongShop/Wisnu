import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import 'settings.dart';
import 'store.dart';

/// Izin akses file HP supaya proyek tersimpan di /storage/emulated/0/CodeGlass/Proyek.
class StorageAccess {
  static const sharedPath = '/storage/emulated/0/CodeGlass';

  /// Uji tulis sungguhan — paling andal di semua versi Android.
  static Future<bool> canWriteShared() async {
    if (!Platform.isAndroid) return false;
    try {
      final d = Directory(sharedPath);
      if (!d.existsSync()) d.createSync(recursive: true);
      final f = File(p.join(sharedPath, '.probe'));
      f.writeAsStringSync('ok');
      f.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Sinkronkan status izin ke pengaturan; pindahkan proyek lama jika izin baru diberikan.
  static Future<void> refresh() async {
    final s = AppSettings.instance;
    final ok = await canWriteShared();
    if (ok != s.useShared) {
      s.useShared = ok;
      await s.save();
      if (ok) await ProjectStore.migrateToShared();
    }
  }

  static Future<bool> request() async {
    if (await canWriteShared()) {
      await refresh();
      return true;
    }
    try {
      await Permission.storage.request(); // Android 10 ke bawah
    } catch (_) {}
    if (!await canWriteShared()) {
      try {
        await Permission.manageExternalStorage.request(); // Android 11+: halaman "Akses semua file"
      } catch (_) {}
    }
    await refresh();
    return AppSettings.instance.useShared;
  }

  /// Dialog penjelasan lalu minta izin.
  static Future<void> promptAndRequest(BuildContext context) async {
    final s = AppSettings.instance;
    final go = await permissionDialog(context);
    s.permAsked = true;
    await s.save();
    if (go != true) return;
    final ok = await request();
    if (!context.mounted) return;
    toast(
      context,
      ok
          ? 'Izin diberikan. Proyek disimpan di $sharedPath/Proyek'
          : 'Izin belum diberikan. Proyek tetap aman di memori aplikasi.',
    );
  }
}
