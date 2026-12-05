import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../config.dart';

class AiReply {
  final String reply;
  final String action; // none | create | update
  final String? projectName;
  final Map<String, String> files;
  const AiReply(this.reply, this.action, this.projectName, this.files);
}

class AiException implements Exception {
  final String message;
  AiException(this.message);
  @override
  String toString() => message;
}

/// Klien API enrai (kompatibel OpenAI /v1/chat/completions) dengan streaming SSE.
class AiClient {
  static List<String>? _modelCache;
  static final RegExp _pathRe = RegExp(r'"path"\s*:\s*"((?:[^"\\]|\\.)*)"');

  static const _system = '''
Kamu adalah \"Asisten CodeGlass\", asisten pemrograman di dalam aplikasi editor kode Android.
Kamu membantu pengguna MEMBUAT dan MENGUBAH proyek: Website (HTML/CSS/JS), JavaScript / Node.js (hanya mesin JS browser: console, process, require util/events; tanpa fs/http) dan Python (Pyodide; tanpa input()).

Balas HANYA dengan satu objek JSON mentah (tanpa ``` dan tanpa teks lain) dengan bentuk {\"reply\":string,\"action\":\"none|create|update\",\"project_name\":string,\"files\":[{\"path\":string,\"content\":string}]}. Aturan:
- \"reply\": jawaban singkat dan ramah dalam bahasa pengguna (default Bahasa Indonesia). Jelaskan apa yang kamu buat/ubah dalam 1-4 kalimat. JANGAN menaruh kode di \"reply\".
- \"action\": \"none\" bila hanya mengobrol/menjelaskan; \"create\" untuk proyek BARU; \"update\" untuk mengubah proyek yang sedang terbuka.
- \"project_name\": nama proyek pendek (tanpa spasi aneh) untuk \"create\"; kosongkan bila bukan create.
- \"files\": daftar {path, content}. Isi \"content\" harus file LENGKAP yang siap jalan (bukan potongan/diff). Path relatif, tanpa awalan \"/\", tanpa \"..\". Untuk \"none\", kirim daftar kosong.
- URUTAN files: file utama/entry point dulu (mis. index.html), lalu file pendukung (css, js, data, dst) sesuai urutan dikerjakan.

STRUKTUR FILE (penting):
- Rancang struktur seperti proyek sungguhan yang sesuai kebutuhan, BUKAN template yang sama setiap kali. Buat hanya file yang benar-benar dipakai; tanpa file kosong/placeholder; semua file yang direferensikan harus ada.
- Website: index.html di root. Tambahkan css/style.css, js/app.js bila perlu (boleh dipecah, mis. js/data.js, js/utils.js). Bila proyek butuh data (daftar produk, soal, katalog, dll) taruh di data/database.json (atau data/<nama>.json). Karena preview memakai file://, muat JSON dengan fetch() di dalam try/catch dan sediakan data cadangan di JavaScript agar tetap tampil. Halaman tambahan (about.html, dll) hanya bila memang perlu. Gambar/ikon pakai SVG inline atau folder assets/. Tanpa CDN/dependensi luar agar jalan offline, kecuali diminta. Tampilan modern, responsif, rapi.
- Node.js: index.js + package.json (+ src/..., data/*.json bila perlu). Python: main.py (+ modul/data bila perlu). JavaScript: main.js.
- Nama file/folder huruf kecil dan rapi.
- Pastikan tidak ada error syntax. Jangan menulis komentar berlebihan.
''';

  static String _projectContext(Directory dir) {
    final b = StringBuffer('\n\nPROYEK YANG SEDANG TERBUKA: "${p.basename(dir.path)}".\n');
    final files = <File>[];
    try {
      for (final e in dir.listSync(recursive: true)) {
        if (e is! File) continue;
        final rel = p.relative(e.path, from: dir.path).replaceAll('\\', '/');
        if (rel.startsWith('.git/') || rel.contains('node_modules/')) continue;
        files.add(e);
      }
    } catch (_) {}
    b.writeln('Daftar file:');
    for (final f in files) {
      b.writeln('- ${p.relative(f.path, from: dir.path).replaceAll('\\', '/')}');
    }
    var budget = 60000;
    b.writeln('\nIsi file teks:');
    for (final f in files) {
      if (budget <= 0) break;
      try {
        if (f.lengthSync() > 40000) continue;
        final t = f.readAsStringSync();
        budget -= t.length;
        b.writeln('\n=== ${p.relative(f.path, from: dir.path).replaceAll('\\', '/')} ===\n$t');
      } catch (_) {}
    }
    b.writeln('\nATURAN PROYEK TERBUKA (WAJIB):');
    b.writeln('- Proyek ini SUDAH ADA. JANGAN membuat proyek baru, JANGAN mengganti nama proyek, dan JANGAN memakai action "create". Selalu pakai action "update" dan path yang sama.');
    b.writeln('- Ubah HANYA hal yang diminta pengguna (mis. diminta ubah warna -> ubah warnanya saja). Pertahankan semua isi, struktur, dan file lain apa adanya.');
    b.writeln('- Kirim hanya file yang berubah/baru, dengan isi LENGKAP. Bila perlu file baru, letakkan sesuai struktur proyek yang ada.');
    return b.toString();
  }

  static List<Map<String, String>> _messages(List<ChatMsg> history, String system) {
    final out = <Map<String, String>>[
      {'role': 'system', 'content': system},
    ];
    final recent = history.length > 14 ? history.sublist(history.length - 14) : history;
    for (final m in recent) {
      if (m.error) continue;
      final role = m.user ? 'user' : 'assistant';
      var text = m.text;
      if (!m.user && m.files.isNotEmpty) {
        text += '\n[Kamu ${m.updated ? 'mengubah' : 'membuat'} ${m.files.length} file: ${m.files.join(', ')}]';
      }
      if (out.length > 1 && out.last['role'] == role) {
        out.last['content'] = '${out.last['content']}\n\n$text';
      } else {
        out.add({'role': role, 'content': text});
      }
    }
    while (out.length > 1 && out[1]['role'] != 'user') {
      out.removeAt(1);
    }
    return out;
  }

  /// Daftar model aktif dari GET /v1/models (di-cache di memori).
  static Future<List<String>> models({bool refresh = false}) async {
    if (!refresh && _modelCache != null) return _modelCache!;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse('${AppConfig.baseUrl}/models'));
      req.headers.set('authorization', 'Bearer ${AppConfig.apiKey}');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        final j = jsonDecode(body);
        final data = j is Map ? j['data'] : null;
        if (data is List) {
          final ids = [for (final m in data) if (m is Map && m['id'] is String) m['id'] as String];
          if (ids.isNotEmpty) return _modelCache = ids;
        }
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
    return _modelCache ?? AppConfig.fallbackModels;
  }

  static Future<AiReply> chat({
    required String model,
    required List<ChatMsg> history,
    Directory? project,
    void Function(String path)? onPath,
  }) async {
    final messages = _messages(history, _system + (project != null ? _projectContext(project) : ''));
    if (messages.length < 2) throw AiException('Pesan kosong.');
    var m = model.trim();
    if (m.isEmpty) m = AppConfig.defaultModel;

    final body = <String, dynamic>{
      'model': m,
      'stream': true,
      'temperature': 0.7,
      'messages': messages,
    };

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    final sb = StringBuffer();
    var scanPos = 0;
    void scan() {
      if (onPath == null) return;
      final text = sb.toString();
      for (final m in _pathRe.allMatches(text, scanPos)) {
        var path = m.group(1) ?? '';
        try {
          path = jsonDecode('"$path"') as String;
        } catch (_) {}
        if (path.isNotEmpty) onPath(path);
        scanPos = m.end;
      }
    }

    String finish = '';
    int status;
    try {
      final req = await client.postUrl(Uri.parse('${AppConfig.baseUrl}/chat/completions'));
      req.headers.set('content-type', 'application/json; charset=utf-8');
      req.headers.set('accept', 'text/event-stream');
      req.headers.set('authorization', 'Bearer ${AppConfig.apiKey}');
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(const Duration(seconds: 60));
      status = res.statusCode;

      if (status != 200) {
        final t = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
        Map<String, dynamic> j = {};
        try {
          final v = jsonDecode(t);
          if (v is Map<String, dynamic>) j = v;
        } catch (_) {}
        throw AiException(_httpError(status, j));
      }

      final ct = (res.headers.contentType?.mimeType ?? '').toLowerCase();
      if (ct.contains('json')) {
        // Server membalas non-stream.
        final t = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 180));
        final j = jsonDecode(t);
        final ch = (j is Map ? j['choices'] : null);
        if (ch is List && ch.isNotEmpty) {
          final c0 = ch.first as Map;
          sb.write(c0['message']?['content'] ?? '');
          finish = (c0['finish_reason'] ?? '').toString();
        }
      } else {
        var pending = '';
        await for (final chunk in res.transform(utf8.decoder).timeout(const Duration(seconds: 120))) {
          pending += chunk;
          var nl = pending.indexOf('\n');
          while (nl >= 0) {
            final line = pending.substring(0, nl).trim();
            pending = pending.substring(nl + 1);
            nl = pending.indexOf('\n');
            if (!line.startsWith('data:')) continue;
            final data = line.substring(5).trim();
            if (data.isEmpty || data == '[DONE]') continue;
            try {
              final j = jsonDecode(data);
              if (j is! Map) continue;
              if (j['error'] != null) {
                final e = j['error'];
                throw AiException('Gagal: ${e is Map ? e['message'] : e}');
              }
              final ch = j['choices'];
              if (ch is List && ch.isNotEmpty) {
                final c0 = ch.first as Map;
                final d = c0['delta'];
                if (d is Map && d['content'] is String) {
                  sb.write(d['content']);
                  scan();
                }
                final fr = c0['finish_reason'];
                if (fr is String && fr.isNotEmpty) finish = fr;
              }
            } on AiException {
              rethrow;
            } catch (_) {}
          }
        }
      }
    } on SocketException {
      throw AiException('Tidak ada koneksi internet. Periksa jaringan lalu coba lagi.');
    } on TimeoutException {
      throw AiException('Waktu habis menunggu AI. Coba lagi atau minta proyek yang lebih sederhana.');
    } on HandshakeException {
      throw AiException('Koneksi aman ke server gagal.');
    } on HttpException {
      throw AiException('Koneksi ke server terputus. Coba lagi.');
    } finally {
      client.close(force: true);
    }

    var raw = sb.toString().replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
    raw = raw.replaceAll(RegExp(r'^```(?:json)?\s*'), '').replaceAll(RegExp(r'\s*```$'), '').trim();
    final o = _tryJson(raw);
    if (o == null) {
      if (finish == 'length') {
        throw AiException('Jawaban AI terpotong karena terlalu panjang. Minta proyek yang lebih sederhana atau bagi per bagian.');
      }
      if (raw.isEmpty) throw AiException('AI mengembalikan jawaban kosong. Coba kirim ulang.');
      return AiReply(raw, 'none', null, {});
    }

    final files = <String, String>{};
    final fl = o['files'];
    if (fl is List) {
      for (final f in fl) {
        if (f is Map && f['path'] is String && f['content'] is String) {
          files[f['path'] as String] = f['content'] as String;
        }
      }
    }
    var action = (o['action'] ?? 'none').toString();
    if (files.isEmpty) action = 'none';
    final pn = (o['project_name'] ?? '').toString().trim();
    return AiReply((o['reply'] ?? '').toString().trim(), action, pn.isEmpty ? null : pn, files);
  }

  static Map<String, dynamic>? _tryJson(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    try {
      final v = jsonDecode(t);
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    final a = t.indexOf('{');
    final b = t.lastIndexOf('}');
    if (a >= 0 && b > a) {
      try {
        final v = jsonDecode(t.substring(a, b + 1));
        if (v is Map<String, dynamic>) return v;
      } catch (_) {}
    }
    return null;
  }

  static String _httpError(int code, Map<String, dynamic> j) {
    final e = j['error'];
    final msg = (e is Map ? e['message'] : e ?? '').toString();
    switch (code) {
      case 401:
        return 'API key ditolak server (401). Hubungi pembuat aplikasi.';
      case 429:
        return 'Terlalu sering (batas 20 permintaan/menit). Tunggu sebentar lalu coba lagi.';
      case 502:
        return 'Provider AI sedang gagal (502). Coba lagi atau ganti model di pengaturan.';
      case 500:
        return 'Server sedang bermasalah (500). Coba lagi sebentar lagi.';
      default:
        return 'Gagal ($code): $msg';
    }
  }
}
