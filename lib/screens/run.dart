import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../services/engine.dart';
import '../theme.dart';
import '../widgets/glass.dart';

class _Line {
  final String text;
  final String kind;
  _Line(this.text, this.kind);
}

/// Menjalankan JavaScript / Node.js (mode browser) atau Python (Pyodide) dan menampilkan output.
class RunScreen extends StatefulWidget {
  final String title;
  final String code;
  final Lang lang;
  const RunScreen({super.key, required this.title, required this.code, required this.lang});

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen> {
  final List<_Line> _out = [];
  final ScrollController _sc = ScrollController();
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _add(String text, String kind) {
    if (!mounted) return;
    setState(() {
      for (final l in text.split('\n')) {
        _out.add(_Line(l, kind));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_sc.hasClients) _sc.jumpTo(_sc.position.maxScrollExtent);
    });
  }

  Future<void> _start() async {
    setState(() {
      _out.clear();
      _running = true;
    });
    void onEv(Map<String, dynamic> m) {
      if (m['type'] == 'out') _add((m['text'] ?? '').toString(), (m['kind'] ?? 'log').toString());
    }

    if (widget.lang == Lang.py && Engine.instance.pyState.value != 'ready') {
      _add('Memuat Python (Pyodide)… butuh internet saat pertama kali, mohon tunggu.', 'info');
    }
    final r = widget.lang == Lang.py
        ? await Engine.instance.runPy(widget.code, onEv)
        : await Engine.instance.runJs(widget.code, onEv);
    if (!mounted) return;
    setState(() => _running = false);
    if (r['message'] != null && r['ok'] != true) _add(r['message'].toString(), 'error');
    _add(r['ok'] == true ? '— selesai —' : '— berhenti dengan error —', r['ok'] == true ? 'info' : 'error');
  }

  Color _color(String k) {
    switch (k) {
      case 'warn':
        return AppColors.warn;
      case 'error':
        return AppColors.danger;
      case 'info':
        return AppColors.cyan;
      default:
        return const Color(0xFFE8E8EA);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LiquidBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text('Jalankan · ${widget.title}', style: AppFonts.ui(size: 16, weight: FontWeight.w800)),
          actions: [
            IconButton(
              tooltip: 'Salin output',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _out.map((e) => e.text).join('\n')));
                toast(context, 'Output disalin');
              },
            ),
            IconButton(tooltip: 'Jalankan ulang', icon: const Icon(Icons.replay_rounded), onPressed: _running ? null : _start),
          ],
          bottom: _running
              ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
              : null,
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: SizedBox.expand(
            child: GlassCard(
              tone: GlassTone.charcoal,
              blur: 26,
              radius: 24,
              padding: const EdgeInsets.all(14),
              child: SelectionArea(
                child: ListView.builder(
                  controller: _sc,
                  itemCount: _out.length,
                  itemBuilder: (_, i) => Text(
                    _out[i].text,
                    style: AppFonts.code(size: 13, height: 1.45, color: _color(_out[i].kind)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
