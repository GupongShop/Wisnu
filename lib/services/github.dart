import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show consolidateHttpClientResponseBytes;

class GhException implements Exception {
  final String message;
  final int? status;
  GhException(this.message, [this.status]);
  @override
  String toString() => message;
}

class GhUser {
  final String login;
  final String avatar;
  const GhUser(this.login, this.avatar);
}

class GhRepo {
  final String fullName;
  final bool private;
  final String branch;
  const GhRepo(this.fullName, this.private, this.branch);
}

class GhFile {
  final String content;
  final bool base64;
  const GhFile(this.content, {this.base64 = false});
}

class _Res {
  final int status;
  final Uint8List bytes;
  final String? location;
  _Res(this.status, this.bytes, this.location);
  String get text => utf8.decode(bytes, allowMalformed: true);
  dynamic get json {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  bool get ok => status >= 200 && status < 300;
}

/// Klien GitHub REST API minimal (validasi token, repo, commit file, GitHub Actions).
class GhApi {
  final String token;
  GhApi(this.token);

  static const _api = 'https://api.github.com';
  static const workflowPath = '.github/workflows/build.yml';

  Future<_Res> _send(
    String method,
    String url, {
    Object? body,
    bool auth = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await c.openUrl(method, Uri.parse(url));
      req.followRedirects = false;
      req.headers.set('user-agent', 'CodeGlass');
      if (auth) {
        req.headers.set('accept', 'application/vnd.github+json');
        req.headers.set('x-github-api-version', '2022-11-28');
        req.headers.set('authorization', 'Bearer $token');
      }
      if (body != null) {
        req.headers.set('content-type', 'application/json; charset=utf-8');
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(timeout);
      final bytes = await consolidateHttpClientResponseBytes(res).timeout(timeout);
      return _Res(res.statusCode, bytes, res.headers.value('location'));
    } on SocketException {
      throw GhException('Tidak ada koneksi internet.');
    } on TimeoutException {
      throw GhException('Waktu habis menghubungi GitHub.');
    } on HandshakeException {
      throw GhException('Koneksi aman ke GitHub gagal.');
    } on HttpException {
      throw GhException('Koneksi ke GitHub terputus.');
    } finally {
      c.close(force: true);
    }
  }

  GhException _err(_Res r, String what) {
    final j = r.json;
    final m = j is Map ? (j['message'] ?? '').toString() : '';
    switch (r.status) {
      case 401:
        return GhException('Token tidak valid atau sudah kedaluwarsa.', 401);
      case 403:
        return GhException('Akses ditolak. Pastikan token punya izin repo & workflow. $m'.trim(), 403);
      case 404:
        return GhException('$what tidak ditemukan atau token tidak punya izin. $m'.trim(), 404);
      case 409:
        return GhException('Repository masih kosong. Buat minimal satu commit (mis. README) dulu.', 409);
      default:
        return GhException('GitHub error ${r.status}: $m'.trim(), r.status);
    }
  }

  Map<String, dynamic> _obj(_Res r, String what) {
    if (!r.ok) throw _err(r, what);
    final j = r.json;
    if (j is Map<String, dynamic>) return j;
    return <String, dynamic>{};
  }

  Future<GhUser> user() async {
    final j = _obj(await _send('GET', '$_api/user'), 'Akun');
    return GhUser((j['login'] ?? '').toString(), (j['avatar_url'] ?? '').toString());
  }

  Future<List<GhRepo>> repos() async {
    final out = <GhRepo>[];
    for (var page = 1; page <= 3; page++) {
      final r = await _send('GET', '$_api/user/repos?per_page=100&sort=updated&page=$page');
      if (!r.ok) throw _err(r, 'Repository');
      final j = r.json;
      if (j is! List || j.isEmpty) break;
      for (final e in j) {
        if (e is! Map) continue;
        final perms = e['permissions'];
        if (perms is Map && perms['push'] != true) continue; // tidak bisa menulis
        out.add(GhRepo((e['full_name'] ?? '').toString(), e['private'] == true, (e['default_branch'] ?? 'main').toString()));
      }
      if (j.length < 100) break;
    }
    return out;
  }

  Future<String> defaultBranch(String repo) async {
    final j = _obj(await _send('GET', '$_api/repos/$repo'), 'Repository');
    return (j['default_branch'] ?? 'main').toString();
  }

  /// Satu commit berisi semua [files] (folder dibuat otomatis dari path).
  Future<void> commitFiles(String repo, String branch, Map<String, GhFile> files, String message) async {
    final ref = _obj(await _send('GET', '$_api/repos/$repo/git/ref/heads/$branch'), 'Branch $branch');
    final headSha = (ref['object']?['sha'] ?? '').toString();
    final commit = _obj(await _send('GET', '$_api/repos/$repo/git/commits/$headSha'), 'Commit');
    final baseTree = (commit['tree']?['sha'] ?? '').toString();
    final entries = <Map<String, dynamic>>[];
    for (final e in files.entries) {
      final b = _obj(
        await _send('POST', '$_api/repos/$repo/git/blobs',
            body: {'content': e.value.content, 'encoding': e.value.base64 ? 'base64' : 'utf-8'}),
        'Blob',
      );
      entries.add({'path': e.key, 'mode': '100644', 'type': 'blob', 'sha': b['sha']});
    }
    final tree = _obj(
      await _send('POST', '$_api/repos/$repo/git/trees', body: {'base_tree': baseTree, 'tree': entries}),
      'Tree',
    );
    final nc = _obj(
      await _send('POST', '$_api/repos/$repo/git/commits', body: {
        'message': message,
        'tree': tree['sha'],
        'parents': [headSha],
      }),
      'Commit baru',
    );
    _obj(await _send('PATCH', '$_api/repos/$repo/git/refs/heads/$branch', body: {'sha': nc['sha']}), 'Branch $branch');
  }

  Future<int> latestRunId(String repo) async {
    final j = _obj(await _send('GET', '$_api/repos/$repo/actions/runs?per_page=1'), 'Actions');
    final l = j['workflow_runs'];
    if (l is List && l.isNotEmpty) return (l.first['id'] as num).toInt();
    return 0;
  }

  /// Run baru (id > [afterId]) milik build.yml, atau null.
  Future<Map<String, dynamic>?> newRun(String repo, int afterId) async {
    final j = _obj(await _send('GET', '$_api/repos/$repo/actions/runs?per_page=10'), 'Actions');
    final l = j['workflow_runs'];
    if (l is! List) return null;
    Map<String, dynamic>? best;
    for (final r in l) {
      if (r is! Map<String, dynamic>) continue;
      final id = (r['id'] as num).toInt();
      if (id <= afterId) continue;
      if (!(r['path'] ?? '').toString().startsWith(workflowPath)) continue;
      if (best == null || id > (best['id'] as num).toInt()) best = r;
    }
    return best;
  }

  Future<void> dispatch(String repo, String branch) async {
    final r = await _send('POST', '$_api/repos/$repo/actions/workflows/build.yml/dispatches', body: {'ref': branch});
    if (r.status == 204) return;
    if (r.status == 422) {
      throw GhException('Workflow tidak mendukung pemicu manual. Tambahkan "workflow_dispatch" atau "push" di build.yml.', 422);
    }
    throw _err(r, 'Workflow build.yml');
  }

  Future<Map<String, dynamic>> run(String repo, int id) async =>
      _obj(await _send('GET', '$_api/repos/$repo/actions/runs/$id'), 'Run');

  /// Daftar langkah semua job: {name, status, conclusion}.
  Future<List<Map<String, String>>> steps(String repo, int id) async {
    final j = _obj(await _send('GET', '$_api/repos/$repo/actions/runs/$id/jobs'), 'Jobs');
    final jobs = j['jobs'];
    final out = <Map<String, String>>[];
    if (jobs is! List) return out;
    for (final job in jobs) {
      if (job is! Map) continue;
      final st = job['steps'];
      final prefix = jobs.length > 1 ? '${job['name']} · ' : '';
      if (st is List) {
        for (final s in st) {
          if (s is! Map) continue;
          out.add({
            'name': '$prefix${s['name']}',
            'status': (s['status'] ?? '').toString(),
            'conclusion': (s['conclusion'] ?? '').toString(),
          });
        }
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> artifacts(String repo, int runId) async {
    final j = _obj(await _send('GET', '$_api/repos/$repo/actions/runs/$runId/artifacts'), 'Artifact');
    final l = j['artifacts'];
    if (l is! List) return [];
    return [for (final a in l) if (a is Map<String, dynamic> && a['expired'] != true) a];
  }

  Future<Uint8List> _download(String url, String what) async {
    final r = await _send('GET', url, timeout: const Duration(minutes: 6));
    if (r.status == 302 && r.location != null) {
      final d = await _send('GET', r.location!, auth: false, timeout: const Duration(minutes: 6));
      if (!d.ok) throw GhException('Gagal mengunduh $what (${d.status}).');
      return d.bytes;
    }
    if (r.ok) return r.bytes;
    throw _err(r, what);
  }

  Future<Uint8List> downloadArtifact(String repo, int artifactId) =>
      _download('$_api/repos/$repo/actions/artifacts/$artifactId/zip', 'Artifact');

  Future<Uint8List> downloadLogs(String repo, int runId) =>
      _download('$_api/repos/$repo/actions/runs/$runId/logs', 'Log build');
}
