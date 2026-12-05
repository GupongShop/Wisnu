import 'dart:io';

import 'package:flutter/foundation.dart';

class ChatMsg {
  final bool user;
  final String text;
  final bool error;
  final List<String> files;
  final String? projectPath;
  final bool updated;

  const ChatMsg.user(this.text)
      : user = true,
        error = false,
        files = const [],
        projectPath = null,
        updated = false;

  const ChatMsg.ai(this.text, {this.files = const [], this.projectPath, this.updated = false})
      : user = false,
        error = false;

  const ChatMsg.error(this.text)
      : user = false,
        error = true,
        files = const [],
        projectPath = null,
        updated = false;
}

/// State global ringan: tab aktif, proyek yang sedang terbuka, chat Asisten AI.
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState instance = AppState._();

  int tab = 0; // 0 Home · 1 Proyek · 2 Asisten AI · 3 Build
  Directory? openProject;
  bool aiBusy = false;
  final List<ChatMsg> chat = [];

  /// true saat laci file dibuka (tab bar disembunyikan).
  final ValueNotifier<bool> navHidden = ValueNotifier<bool>(false);

  /// Naik setiap kali file di disk berubah (AI menulis, proyek dibuat/dihapus, dll).
  final ValueNotifier<int> fsRev = ValueNotifier<int>(0);

  /// Didaftarkan oleh layar proyek yang terbuka.
  VoidCallback? flushProject;
  bool Function()? projectBack;

  void touchFs() => fsRev.value++;

  void setTab(int i) {
    if (tab == i) return;
    tab = i;
    notifyListeners();
  }

  void open(Directory d) {
    openProject = d;
    tab = 1;
    notifyListeners();
  }

  void closeProject() {
    if (openProject == null) return;
    openProject = null;
    navHidden.value = false;
    touchFs();
    notifyListeners();
  }

  void changed() => notifyListeners();
}
