import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import '../widgets/new_project_sheet.dart';
import 'store.dart';

/// Aksi proyek yang dipakai bersama oleh tab Home dan tab Proyek.
class ProjectActions {
  static Future<void> create(BuildContext context) async {
    final r = await showNewProjectSheet(context);
    if (r == null) return;
    try {
      final dir = await ProjectStore.create(r.name, r.template);
      AppState.instance.touchFs();
      AppState.instance.open(dir);
    } catch (e) {
      if (context.mounted) toast(context, 'Gagal membuat proyek: $e');
    }
  }

  static Future<void> importZip(BuildContext context) async {
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
      if (r == null || r.files.isEmpty) return;
      final f = r.files.single;
      List<int> bytes;
      if (f.path != null) {
        bytes = await File(f.path!).readAsBytes();
      } else if (f.bytes != null) {
        bytes = f.bytes!;
      } else {
        throw 'file tidak bisa dibaca';
      }
      final name = f.name.toLowerCase().endsWith('.zip') ? f.name.substring(0, f.name.length - 4) : f.name;
      final dir = await ProjectStore.importZip(bytes, name);
      AppState.instance.touchFs();
      if (context.mounted) toast(context, 'Proyek diimpor: ${p.basename(dir.path)}');
    } catch (e) {
      if (context.mounted) toast(context, 'Gagal impor ZIP: $e');
    }
  }

  static Future<void> exportZip(BuildContext context, Directory d) async {
    try {
      final bytes = ProjectStore.zipDir(d);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Simpan ZIP',
        fileName: '${p.basename(d.path)}.zip',
        bytes: bytes,
      );
      if (path != null && context.mounted) toast(context, 'ZIP disimpan');
    } catch (e) {
      if (context.mounted) toast(context, 'Gagal ekspor: $e');
    }
  }

  static Future<void> delete(BuildContext context, Directory d) async {
    final ok = await confirmDialog(context, 'Hapus proyek?', '${p.basename(d.path)} akan dihapus permanen.',
        ok: 'Hapus', danger: true);
    if (!ok) return;
    final app = AppState.instance;
    if (app.openProject?.path == d.path) app.closeProject();
    try {
      d.deleteSync(recursive: true);
    } catch (e) {
      if (context.mounted) toast(context, 'Gagal menghapus: $e');
    }
    app.touchFs();
  }
}
