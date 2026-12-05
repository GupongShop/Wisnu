import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart';

import '../theme.dart';

/// Preview halaman HTML dari file lokal (CSS/JS/gambar relatif ikut termuat).
class PreviewScreen extends StatefulWidget {
  final File file;
  const PreviewScreen({super.key, required this.file});

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  late final WebViewController _c;
  int _progress = 0;
  String? _err;

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (v) {
          if (mounted) setState(() => _progress = v);
        },
        onWebResourceError: (e) {
          if (mounted && e.isForMainFrame == true) setState(() => _err = e.description);
        },
      ))
      ..loadFile(widget.file.path);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF131416),
        title: Text('Preview · ${p.basename(widget.file.path)}', style: AppFonts.ui(size: 16, weight: FontWeight.w800)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() => _err = null);
              _c.loadFile(widget.file.path);
            },
          ),
        ],
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: _progress / 100, minHeight: 2),
              )
            : null,
      ),
      body: _err != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Gagal memuat: $_err')))
          : WebViewWidget(controller: _c),
    );
  }
}
