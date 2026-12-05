import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config.dart';

/// Pengaturan aplikasi (model AI, status izin) — disimpan di folder privat aplikasi.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  static const defaultModel = AppConfig.defaultModel;

  String model = defaultModel;
  bool useShared = false; // proyek disimpan di /storage/emulated/0/CodeGlass
  bool permAsked = false;
  // Build App / GitHub
  String ghToken = '';
  String ghLogin = '';
  String ghRepo = ''; // owner/nama
  String buildYml = '';
  String buildUrl = '';
  String buildPkg = '';
  String buildName = '';
  String iconPath = '';
  File? _f;

  bool get ghReady => ghToken.isNotEmpty && ghRepo.isNotEmpty && buildYml.isNotEmpty;

  Future<void> load() async {
    try {
      final d = await getApplicationSupportDirectory();
      _f = File(p.join(d.path, 'settings.json'));
      if (await _f!.exists()) {
        final m = jsonDecode(await _f!.readAsString()) as Map<String, dynamic>;
        final saved = (m['model'] ?? defaultModel).toString();
        // Pengaturan lama (Gemini) dibuang, kembali ke model bawaan.
        model = saved.toLowerCase().startsWith('gemini') || saved.trim().isEmpty ? defaultModel : saved;
        useShared = m['useShared'] == true;
        permAsked = m['permAsked'] == true;
        ghToken = (m['ghToken'] ?? '').toString();
        ghLogin = (m['ghLogin'] ?? '').toString();
        ghRepo = (m['ghRepo'] ?? '').toString();
        buildYml = (m['buildYml'] ?? '').toString();
        buildUrl = (m['buildUrl'] ?? '').toString();
        buildPkg = (m['buildPkg'] ?? '').toString();
        buildName = (m['buildName'] ?? '').toString();
        iconPath = (m['iconPath'] ?? '').toString();
      }
    } catch (_) {}
  }

  Future<void> save() async {
    try {
      await _f?.writeAsString(jsonEncode({
        'model': model,
        'useShared': useShared,
        'permAsked': permAsked,
        'ghToken': ghToken,
        'ghLogin': ghLogin,
        'ghRepo': ghRepo,
        'buildYml': buildYml,
        'buildUrl': buildUrl,
        'buildPkg': buildPkg,
        'buildName': buildName,
        'iconPath': iconPath,
      }));
    } catch (_) {}
    notifyListeners();
  }
}
