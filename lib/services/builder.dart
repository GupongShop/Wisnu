import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'github.dart';
import 'notifier.dart';
import 'settings.dart';

enum BuildPhase { idle, preparing, waiting, running, collecting, success, failed }

class BuildStep {
  final String name;
  final String status; // queued | in_progress | completed
  final String conclusion; // success | failure | skipped ...
  const BuildStep(this.name, this.status, this.conclusion);
}

class BuiltFile {
  final String name;
  final String path;
  final int size;
  const BuiltFile(this.name, this.path, this.size);
}

/// Mengatur seluruh proses build lewat GitHub Actions. Singleton, jadi tetap jalan saat pindah tab.
class BuildController extends ChangeNotifier {
  BuildController._();
  static final BuildController instance = BuildController._();

  BuildPhase phase = BuildPhase.idle;
  String status = '';
  List<BuildStep> steps = const [];
  double? progress;
  String? errorText;
  String? logExcerpt;
  String? logPath;
  List<BuiltFile> files = [];
  DateTime? startedAt;
  DateTime? endedAt;
  String appName = '';
  bool _cancel = false;

  bool get busy => phase != BuildPhase.idle && phase != BuildPhase.success && phase != BuildPhase.failed;

  void reset() {
    if (busy) return;
    phase = BuildPhase.idle;
    status = '';
    steps = const [];
    progress = null;
    errorText = null;
    logExcerpt = null;
    logPath = null;
    files = [];
    startedAt = null;
    endedAt = null;
    notifyListeners();
  }

  void cancel() {
    if (busy) {
      _cancel = true;
      status = 'Membatalkan…';
      notifyListeners();
    }
  }

  void _set(BuildPhase ph, String msg) {
    phase = ph;
    status = msg;
    notifyListeners();
  }

  void _fail(String msg) {
    errorText = msg;
    endedAt = DateTime.now();
    phase = BuildPhase.failed;
    status = 'Build gagal';
    progress = null;
    notifyListeners();
    Notifier.show('Build gagal', msg.length > 120 ? '${msg.substring(0, 120)}…' : msg);
  }

  Future<Directory> _dir(String sub) async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, sub));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  Future<Map<String, dynamic>?> _waitRun(GhApi api, String repo, int prev, int seconds) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (DateTime.now().isBefore(end)) {
      if (_cancel) return null;
      await Future<void>.delayed(const Duration(seconds: 3));
      final r = await api.newRun(repo, prev);
      if (r != null) return r;
    }
    return null;
  }

  Future<void> start({
    required String url,
    required String pkg,
    required String name,
    String? iconPath,
  }) async {
    if (busy) return;
    final s = AppSettings.instance;
    _cancel = false;
    files = [];
    steps = const [];
    errorText = null;
    logExcerpt = null;
    logPath = null;
    progress = null;
    appName = name;
    startedAt = DateTime.now();
    endedAt = null;
    _set(BuildPhase.preparing, 'Menyiapkan konfigurasi…');

    final api = GhApi(s.ghToken);
    final repo = s.ghRepo;
    int runId = 0;
    try {
      final branch = await api.defaultBranch(repo);
      final prev = await api.latestRunId(repo);

      final cfg = <String, dynamic>{
        'url': url,
        'package': pkg,
        'name': name,
        'icon': iconPath != null ? 'icon.png' : null,
        'builtAt': DateTime.now().toUtc().toIso8601String(),
      };
      final commitFiles = <String, GhFile>{
        'build-config.json': GhFile(const JsonEncoder.withIndent('  ').convert(cfg)),
        if (s.buildYml.isNotEmpty) GhApi.workflowPath: GhFile(s.buildYml),
        if (iconPath != null) 'icon.png': GhFile(base64Encode(await File(iconPath).readAsBytes()), base64: true),
      };
      _set(BuildPhase.preparing, 'Mengirim konfigurasi ke GitHub…');
      await api.commitFiles(repo, branch, commitFiles, 'CodeGlass: build $name');
      if (_cancel) return _cancelled();

      _set(BuildPhase.waiting, 'Menunggu GitHub Actions memulai…');
      var run = await _waitRun(api, repo, prev, 24);
      if (run == null && !_cancel) {
        _set(BuildPhase.waiting, 'Memicu workflow secara manual…');
        await api.dispatch(repo, branch);
        run = await _waitRun(api, repo, prev, 60);
      }
      if (_cancel) return _cancelled();
      if (run == null) {
        throw GhException('Workflow tidak berjalan. Pastikan build.yml punya pemicu "push" atau "workflow_dispatch".');
      }
      runId = (run['id'] as num).toInt();

      _set(BuildPhase.running, 'Build berjalan…');
      var failures = 0;
      Map<String, dynamic> st = run;
      final limit = DateTime.now().add(const Duration(minutes: 45));
      while (true) {
        if (_cancel) return _cancelled();
        try {
          st = await api.run(repo, runId);
          final sl = await api.steps(repo, runId);
          steps = [for (final e in sl) BuildStep(e['name']!, e['status']!, e['conclusion']!)];
          final done = steps.where((e) => e.status == 'completed').length;
          progress = steps.isEmpty ? null : done / steps.length;
          final cur = steps.where((e) => e.status == 'in_progress').toList();
          status = (st['status'] == 'queued' || st['status'] == 'waiting')
              ? 'Menunggu runner GitHub…'
              : (cur.isNotEmpty ? cur.first.name : 'Build berjalan…');
          notifyListeners();
          failures = 0;
        } on GhException {
          if (++failures > 6) rethrow;
        }
        if (st['status'] == 'completed') break;
        if (DateTime.now().isAfter(limit)) throw GhException('Build terlalu lama (lebih dari 45 menit).');
        await Future<void>.delayed(const Duration(seconds: 5));
      }

      final conclusion = (st['conclusion'] ?? '').toString();
      if (conclusion == 'success') {
        await _collect(api, repo, runId);
      } else {
        await _loadLogs(api, repo, runId);
        _fail(conclusion == 'cancelled' ? 'Build dibatalkan di GitHub.' : 'Build gagal ($conclusion). Lihat log di bawah.');
      }
    } on GhException catch (e) {
      if (runId != 0 && phase != BuildPhase.failed) {
        try {
          await _loadLogs(api, repo, runId);
        } catch (_) {}
      }
      _fail(e.message);
    } catch (e) {
      _fail('Terjadi kesalahan: $e');
    }
  }

  void _cancelled() {
    endedAt = DateTime.now();
    phase = BuildPhase.failed;
    status = 'Dibatalkan';
    errorText = 'Pemantauan build dibatalkan. Build di GitHub bisa tetap berjalan.';
    notifyListeners();
  }

  Future<void> _collect(GhApi api, String repo, int runId) async {
    _set(BuildPhase.collecting, 'Mengambil & mengekstrak hasil build…');
    progress = null;
    final arts = await api.artifacts(repo, runId);
    if (arts.isEmpty) {
      _fail('Build berhasil, tetapi workflow tidak mengunggah artifact (actions/upload-artifact).');
      return;
    }
    final out = await _dir('builds');
    final runDir = Directory(p.join(out.path, 'run_$runId'))..createSync(recursive: true);
    final found = <BuiltFile>[];
    for (final a in arts.take(4)) {
      final bytes = await api.downloadArtifact(repo, (a['id'] as num).toInt());
      await _extract(bytes, runDir, found, 0);
    }
    if (found.isEmpty) {
      _fail('Build berhasil, tetapi tidak ada file .apk di artifact.');
      return;
    }
    files = found;
    endedAt = DateTime.now();
    phase = BuildPhase.success;
    status = 'Build berhasil';
    progress = 1;
    notifyListeners();
    Notifier.show('Build berhasil', '${found.length} file APK siap diunduh: ${found.first.name}');
  }

  Future<void> _extract(Uint8List bytes, Directory dir, List<BuiltFile> found, int depth) async {
    Archive arc;
    try {
      arc = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      return;
    }
    for (final f in arc.files) {
      if (!f.isFile) continue;
      final lower = f.name.toLowerCase();
      final data = f.content as List<int>;
      if (lower.endsWith('.apk')) {
        final path = p.join(dir.path, p.basename(f.name));
        await File(path).writeAsBytes(data);
        found.add(BuiltFile(p.basename(f.name), path, data.length));
      } else if (lower.endsWith('.zip') && depth < 2) {
        await _extract(Uint8List.fromList(data), dir, found, depth + 1);
      }
    }
  }

  Future<void> _loadLogs(GhApi api, String repo, int runId) async {
    try {
      final bytes = await api.downloadLogs(repo, runId);
      final arc = ZipDecoder().decodeBytes(bytes);
      var use = arc.files.where((f) => f.isFile && !f.name.contains('/')).toList();
      if (use.isEmpty) use = arc.files.where((f) => f.isFile).toList();
      final sb = StringBuffer();
      for (final f in use) {
        sb.writeln('===== ${f.name} =====');
        sb.writeln(utf8.decode(f.content as List<int>, allowMalformed: true));
      }
      final full = sb.toString().replaceAll(RegExp(r'^\d{4}-\d\d-\d\dT[\d:.]+Z ', multiLine: true), '');
      final dir = await _dir('logs');
      final f = File(p.join(dir.path, 'build-log-$runId.txt'));
      await f.writeAsString(full);
      logPath = f.path;
      logExcerpt = _excerpt(full);
    } catch (e) {
      logExcerpt = 'Gagal mengambil log: $e';
    }
    notifyListeners();
  }

  static String _excerpt(String full) {
    final lines = full.split('\n');
    final errs = lines.where((l) => l.contains('##[error]')).take(20).toList();
    final tail = lines.skip(math.max(0, lines.length - 60)).toList();
    final b = StringBuffer();
    if (errs.isNotEmpty) {
      b.writeln('RINGKASAN ERROR');
      b.writeln(errs.join('\n'));
      b.writeln();
    }
    b.writeln('LOG TERAKHIR');
    b.write(tail.join('\n'));
    final t = b.toString();
    return t.length > 12000 ? t.substring(t.length - 12000) : t;
  }
}
