import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'settings.dart';
import 'storage_access.dart';

enum ProjectTemplate { website, nodejs, python, javascript }

String templateLabel(ProjectTemplate t) {
  switch (t) {
    case ProjectTemplate.website:
      return 'Website (HTML)';
    case ProjectTemplate.nodejs:
      return 'Node.js';
    case ProjectTemplate.python:
      return 'Python';
    case ProjectTemplate.javascript:
      return 'JavaScript';
  }
}

class ProjectStore {
  static Future<Directory> internalRoot() async {
    final d = await getApplicationDocumentsDirectory();
    final r = Directory(p.join(d.path, 'projects'));
    if (!await r.exists()) await r.create(recursive: true);
    return r;
  }

  /// Folder proyek: penyimpanan HP (jika izin diberikan) atau memori aplikasi.
  static Future<Directory> root() async {
    if (AppSettings.instance.useShared) {
      try {
        final r = Directory(p.join(StorageAccess.sharedPath, 'Proyek'));
        if (!await r.exists()) await r.create(recursive: true);
        return r;
      } catch (_) {}
    }
    return internalRoot();
  }

  static Future<List<Directory>> list() async {
    final out = <Directory>[];
    final r = await root();
    out.addAll(r.listSync().whereType<Directory>());
    final ir = await internalRoot();
    if (ir.path != r.path) out.addAll(ir.listSync().whereType<Directory>());
    out.sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
    return out;
  }

  static String locationLabel() => AppSettings.instance.useShared
      ? '${StorageAccess.sharedPath}/Proyek'
      : 'Memori aplikasi (belum ada izin akses file)';

  static void _copyDir(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final e in from.listSync(recursive: true)) {
      final rel = p.relative(e.path, from: from.path);
      if (e is Directory) {
        Directory(p.join(to.path, rel)).createSync(recursive: true);
      } else if (e is File) {
        final out = File(p.join(to.path, rel));
        out.parent.createSync(recursive: true);
        e.copySync(out.path);
      }
    }
  }

  /// Pindahkan proyek dari memori aplikasi ke penyimpanan HP setelah izin diberikan.
  static Future<void> migrateToShared() async {
    try {
      final ir = await internalRoot();
      final items = ir.listSync().whereType<Directory>().toList();
      if (items.isEmpty) return;
      for (final d in items) {
        final dest = await _freshDir(p.basename(d.path));
        await dest.delete();
        _copyDir(d, dest);
        d.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  /// Normalisasi path relatif dari AI / pengguna; null jika berbahaya.
  static String? safeRel(String path) {
    var n = path.trim().replaceAll('\\', '/');
    while (n.startsWith('./')) {
      n = n.substring(2);
    }
    if (n.isEmpty || n.startsWith('/') || n.endsWith('/') || n.split('/').contains('..')) return null;
    return n;
  }

  static Future<List<String>> writeFiles(Directory dir, Map<String, String> files) async {
    final written = <String>[];
    for (final e in files.entries) {
      final rel = safeRel(e.key);
      if (rel == null) continue;
      final f = File(p.join(dir.path, rel));
      await f.parent.create(recursive: true);
      await f.writeAsString(e.value);
      written.add(rel);
    }
    return written;
  }

  static Future<(Directory, List<String>)> createWithFiles(String name, Map<String, String> files) async {
    final dir = await _freshDir(name);
    final written = await writeFiles(dir, files);
    return (dir, written);
  }

  static String safeName(String n) {
    final s = n.trim().replaceAll(RegExp(r'[^\w\- .]'), '_');
    return s.isEmpty ? 'proyek' : s;
  }

  static Future<Directory> _freshDir(String name) async {
    final r = await root();
    final base = safeName(name);
    var dir = Directory(p.join(r.path, base));
    var i = 2;
    while (await dir.exists()) {
      dir = Directory(p.join(r.path, '$base-$i'));
      i++;
    }
    await dir.create(recursive: true);
    return dir;
  }

  static Future<Directory> create(String name, ProjectTemplate t) async {
    final dir = await _freshDir(name);
    for (final e in _templates[t]!.entries) {
      final f = File(p.join(dir.path, e.key));
      await f.parent.create(recursive: true);
      await f.writeAsString(e.value);
    }
    return dir;
  }

  static Future<Directory> importZip(List<int> bytes, String name) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    final names = archive.files.where((f) => f.isFile).map((f) => f.name.replaceAll('\\', '/')).toList();
    var prefix = '';
    if (names.isNotEmpty) {
      final firsts = names.map((n) => n.split('/').first).toSet();
      if (firsts.length == 1 && names.every((n) => n.contains('/'))) prefix = '${firsts.first}/';
    }
    final dir = await _freshDir(name);
    for (final f in archive.files) {
      if (!f.isFile) continue;
      var n = f.name.replaceAll('\\', '/');
      if (prefix.isNotEmpty && n.startsWith(prefix)) n = n.substring(prefix.length);
      if (n.isEmpty || n.startsWith('/') || n.split('/').contains('..')) continue;
      if (n.startsWith('.git/') || n.contains('node_modules/') || n.startsWith('__MACOSX/')) continue;
      final out = File(p.join(dir.path, n));
      await out.parent.create(recursive: true);
      await out.writeAsBytes(f.content as List<int>);
    }
    return dir;
  }

  static Uint8List zipDir(Directory dir) {
    final a = Archive();
    for (final e in dir.listSync(recursive: true)) {
      if (e is File) {
        final rel = p.relative(e.path, from: dir.path).replaceAll('\\', '/');
        final bytes = e.readAsBytesSync();
        a.addFile(ArchiveFile(rel, bytes.length, bytes));
      }
    }
    return Uint8List.fromList(ZipEncoder().encode(a)!);
  }

  static String kindOf(Directory d) {
    if (File(p.join(d.path, 'index.html')).existsSync()) return 'Website';
    if (File(p.join(d.path, 'package.json')).existsSync()) return 'Node.js';
    try {
      for (final e in d.listSync(recursive: true)) {
        if (e is File && e.path.endsWith('.py')) return 'Python';
      }
    } catch (_) {}
    return 'JavaScript';
  }

  static int fileCount(Directory d) {
    try {
      return d.listSync(recursive: true).whereType<File>().length;
    } catch (_) {
      return 0;
    }
  }

  static final Map<ProjectTemplate, Map<String, String>> _templates = {
    ProjectTemplate.website: {
      'index.html': r'''<!DOCTYPE html>
<html lang="id">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Website Saya</title>
  <link rel="stylesheet" href="css/style.css">
</head>
<body>
  <main class="card">
    <h1>Halo, CodeGlass 👋</h1>
    <p id="msg">Edit file ini lalu tekan tombol Play untuk preview.</p>
    <button id="btn">Klik saya</button>
  </main>
  <script src="js/app.js"></script>
</body>
</html>
''',
      'css/style.css': r'''* { box-sizing: border-box; }
body {
  margin: 0;
  min-height: 100vh;
  display: grid;
  place-items: center;
  font-family: system-ui, sans-serif;
  color: #fff;
  background: linear-gradient(135deg, #0b1020, #1b0f3a);
}
.card {
  padding: 32px;
  border-radius: 24px;
  text-align: center;
  background: rgba(255, 255, 255, 0.12);
  border: 1px solid rgba(255, 255, 255, 0.25);
  backdrop-filter: blur(18px);
}
button {
  padding: 10px 20px;
  border: 0;
  border-radius: 999px;
  color: #fff;
  background: #6c8cff;
  font-size: 16px;
}
''',
      'js/app.js': r'''const btn = document.getElementById('btn');
const msg = document.getElementById('msg');
let n = 0;
btn.addEventListener('click', () => {
  n++;
  msg.textContent = 'Kamu klik ' + n + ' kali';
});
''',
    },
    ProjectTemplate.nodejs: {
      'index.js': r'''const util = require('util');

function sapa(nama) {
  return `Halo, ${nama}!`;
}

console.log(sapa('Node.js'));
console.log(util.format('Hasil:', { a: 1, b: [1, 2, 3] }));
''',
      'package.json': r'''{
  "name": "proyek-node",
  "version": "1.0.0",
  "main": "index.js",
  "scripts": {
    "start": "node index.js"
  }
}
''',
    },
    ProjectTemplate.python: {
      'main.py': r'''def sapa(nama):
    return f"Halo, {nama}!"


for i in range(3):
    print(sapa("Python"), i)
''',
    },
    ProjectTemplate.javascript: {
      'main.js': r'''const angka = [1, 2, 3, 4, 5];
const kuadrat = angka.map((x) => x * x);
console.log('Kuadrat:', kuadrat);
''',
    },
  };
}
