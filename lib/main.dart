import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'screens/shell.dart';
import 'services/engine.dart';
import 'services/settings.dart';
import 'services/storage_access.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load();
  await StorageAccess.refresh(); // sinkronkan status izin akses file
  Engine.instance.init(); // controller dibuat sinkron; HTML dimuat di latar belakang
  runApp(const CodeGlassApp());
}

/// Gulir halus ala iOS di seluruh aplikasi.
class _SmoothScroll extends MaterialScrollBehavior {
  const _SmoothScroll();
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class CodeGlassApp extends StatelessWidget {
  const CodeGlassApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CodeGlass',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      scrollBehavior: const _SmoothScroll(),
      // WebView 1x1 piksel yang menjadi "mesin" cek syntax & runner JS/Python.
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [
          child ?? const SizedBox.shrink(),
          Positioned(
            right: 0,
            bottom: 0,
            width: 1,
            height: 1,
            child: WebViewWidget(controller: Engine.instance.controller),
          ),
        ],
      ),
      home: const Shell(),
    );
  }
}
