import 'dart:convert';
import 'dart:math' as math;

import '../models.dart';
import 'engine.dart';

class Checker {
  static Future<CheckResult> check(String rel, String content) async {
    switch (langOf(rel)) {
      case Lang.js:
        return CheckResult(await _js(rel, content));
      case Lang.json:
        return CheckResult(_json(rel, content));
      case Lang.css:
        return CheckResult(_css(rel, content));
      case Lang.html:
        return CheckResult(await _html(rel, content));
      case Lang.py:
        return _py(rel, content);
      default:
        return const CheckResult([]);
    }
  }

  // ---------------- JavaScript / Node.js ----------------
  static Future<List<Problem>> _js(String rel, String code, {int lineOffset = 0}) async {
    if (code.trim().isEmpty) return [];
    final r = await Engine.instance.checkJs(code);
    if (r['ok'] == true) return [];
    return [
      Problem(
        rel,
        ((r['line'] as num?)?.toInt() ?? 1) + lineOffset,
        (r['col'] as num?)?.toInt() ?? 0,
        (r['message'] ?? 'Syntax error').toString(),
      )
    ];
  }

  // ---------------- Python ----------------
  static Future<CheckResult> _py(String rel, String code) async {
    if (code.trim().isEmpty) return const CheckResult([]);
    final eng = Engine.instance;
    const fallbackNote = 'Pyodide belum siap (butuh internet sekali). Memakai pemeriksaan dasar.';
    if (eng.pyState.value != 'ready') {
      eng.warmUpPy();
      return CheckResult(PyHeuristic.check(rel, code), fallbackNote);
    }
    final r = await eng.checkPy(code);
    if (r['unavailable'] == true) return CheckResult(PyHeuristic.check(rel, code), fallbackNote);
    if (r['ok'] == true) return const CheckResult([]);
    return CheckResult([
      Problem(
        rel,
        (r['line'] as num?)?.toInt() ?? 1,
        (r['col'] as num?)?.toInt() ?? 0,
        (r['message'] ?? 'SyntaxError').toString(),
      )
    ]);
  }

  // ---------------- JSON ----------------
  static List<Problem> _json(String rel, String s) {
    if (s.trim().isEmpty) return [];
    try {
      jsonDecode(s);
      return [];
    } on FormatException catch (e) {
      final off = math.min(e.offset ?? 0, s.length);
      var line = 1, col = 1;
      for (var i = 0; i < off; i++) {
        if (s.codeUnitAt(i) == 10) {
          line++;
          col = 1;
        } else {
          col++;
        }
      }
      return [Problem(rel, line, col, 'JSON tidak valid: ${e.message}')];
    }
  }

  // ---------------- CSS ----------------
  static String _blank(String s) => s.replaceAll(RegExp(r'[^\n]'), ' ');

  static List<Problem> _css(String rel, String src) {
    final probs = <Problem>[];
    var m = src.replaceAllMapped(RegExp(r'/\*[\s\S]*?\*/'), (x) => _blank(x[0]!));
    final open = m.indexOf('/*');
    if (open >= 0) {
      probs.add(Problem(rel, _lineAt(m, open), 1, 'Komentar /* tidak ditutup'));
      m = m.substring(0, open);
    }
    m = m.replaceAllMapped(RegExp(r'"[^"\n]*"'), (x) => _blank(x[0]!));
    m = m.replaceAllMapped(RegExp(r"'[^'\n]*'"), (x) => _blank(x[0]!));
    final stack = <List<int>>[];
    var line = 1, col = 0;
    for (var i = 0; i < m.length; i++) {
      final c = m[i];
      col++;
      if (c == '\n') {
        line++;
        col = 0;
      } else if (c == '{') {
        stack.add([line, col]);
      } else if (c == '}') {
        if (stack.isEmpty) {
          probs.add(Problem(rel, line, col, "Tanda '}' tidak punya pembuka"));
        } else {
          stack.removeLast();
        }
      }
    }
    for (final b in stack) {
      probs.add(Problem(rel, b[0], b[1], "Tanda '{' tidak ditutup"));
    }
    return probs;
  }

  // ---------------- HTML ----------------
  static int _lineAt(String s, int off) {
    var n = 1;
    for (var i = 0; i < off && i < s.length; i++) {
      if (s.codeUnitAt(i) == 10) n++;
    }
    return n;
  }

  static const _void = {
    'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'param', 'source', 'track', 'wbr'
  };
  static const _optional = {
    'p', 'li', 'dt', 'dd', 'tr', 'td', 'th', 'thead', 'tbody', 'tfoot', 'option', 'colgroup', 'head', 'body', 'html'
  };

  static Future<List<Problem>> _html(String rel, String src) async {
    final probs = <Problem>[];

    // 1) Cek <script> inline lewat mesin JavaScript.
    final sre = RegExp(r'<script\b([^>]*)>([\s\S]*?)</script\s*>', caseSensitive: false);
    for (final m in sre.allMatches(src)) {
      final attrs = m.group(1) ?? '';
      final body = m.group(2) ?? '';
      if (body.trim().isEmpty) continue;
      final tm = RegExp(r'''type\s*=\s*["']?([^"'\s>]+)''', caseSensitive: false).firstMatch(attrs);
      final t = tm?.group(1)?.toLowerCase();
      if (t != null && t != 'module' && !t.contains('javascript')) continue;
      final startLine = _lineAt(src, m.start + (m.group(0)!.indexOf('>') + 1));
      probs.addAll(await _js(rel, body, lineOffset: startLine - 1));
    }

    // 2) Cek keseimbangan tag.
    var masked = src.replaceAllMapped(RegExp(r'<!--[\s\S]*?-->'), (x) => _blank(x[0]!));
    masked = masked.replaceAllMapped(
      RegExp(r'(<(script|style)\b[^>]*>)([\s\S]*?)(</\2\s*>)', caseSensitive: false),
      (x) => x[1]! + _blank(x[3]!) + x[4]!,
    );
    final tagRe = RegExp(r'''<(/?)([a-zA-Z][\w:-]*)((?:"[^"]*"|'[^']*'|[^>"'])*)>''');
    final stack = <List<Object>>[]; // [nama, baris]
    var curLine = 1, lastOff = 0;
    int lineAt(int off) {
      for (var i = lastOff; i < off; i++) {
        if (masked.codeUnitAt(i) == 10) curLine++;
      }
      lastOff = off;
      return curLine;
    }

    for (final m in tagRe.allMatches(masked)) {
      final close = m[1] == '/';
      final name = m[2]!.toLowerCase();
      final line = lineAt(m.start);
      final selfClose = m[3]!.trimRight().endsWith('/');
      if (!close) {
        if (selfClose || _void.contains(name)) continue;
        stack.add([name, line]);
      } else {
        if (_void.contains(name)) continue;
        final idx = stack.lastIndexWhere((t) => t[0] == name);
        if (idx == -1) {
          probs.add(Problem(rel, line, 1, 'Penutup </$name> tanpa tag pembuka', warning: true));
        } else {
          for (var k = stack.length - 1; k > idx; k--) {
            final t = stack[k];
            if (!_optional.contains(t[0])) {
              probs.add(Problem(rel, t[1] as int, 1, 'Tag <${t[0]}> tidak ditutup', warning: true));
            }
          }
          stack.removeRange(idx, stack.length);
        }
      }
    }
    for (final t in stack) {
      if (!_optional.contains(t[0])) {
        probs.add(Problem(rel, t[1] as int, 1, 'Tag <${t[0]}> tidak ditutup', warning: true));
      }
    }
    probs.sort((a, b) => a.line.compareTo(b.line));
    return probs;
  }
}

class _Br {
  final String ch;
  final int line;
  final int col;
  _Br(this.ch, this.line, this.col);
}

/// Pemeriksaan dasar Python (offline): string, kurung, titik dua, indentasi.
class PyHeuristic {
  static final _blockRe =
      RegExp(r'^(?:async\s+)?(?:if|elif|else|for|while|def|class|try|except|finally|with)\b');

  static List<Problem> check(String file, String s) {
    final probs = <Problem>[];
    final m = StringBuffer();
    final n = s.length;
    var i = 0, line = 1, qLine = 0;
    String? quote;

    // 1) Samarkan string & komentar (jumlah baris tetap sama).
    while (i < n) {
      final c = s[i];
      final q = quote;
      if (q == null) {
        if (c == '#') {
          while (i < n && s[i] != '\n') {
            m.write(' ');
            i++;
          }
          continue;
        }
        if (c == '"' || c == "'") {
          if (i + 2 < n && s[i + 1] == c && s[i + 2] == c) {
            quote = c * 3;
            qLine = line;
            m.write('   ');
            i += 3;
            continue;
          }
          quote = c;
          qLine = line;
          m.write(' ');
          i++;
          continue;
        }
        if (c == '\n') line++;
        m.write(c);
        i++;
      } else {
        if (c == '\\' && i + 1 < n) {
          m.write(' ');
          if (s[i + 1] == '\n') {
            m.write('\n');
            line++;
          } else {
            m.write(' ');
          }
          i += 2;
          continue;
        }
        if (s.startsWith(q, i)) {
          m.write(' ' * q.length);
          i += q.length;
          quote = null;
          continue;
        }
        if (c == '\n') {
          if (q.length == 1) {
            probs.add(Problem(file, qLine, 0, 'String tidak ditutup (akhir baris saat membaca string)'));
            quote = null;
          }
          m.write('\n');
          line++;
          i++;
          continue;
        }
        m.write(' ');
        i++;
      }
    }
    if (quote != null) {
      probs.add(Problem(file, qLine, 0, 'String (kutip tiga) tidak ditutup'));
    }

    // 2) Kurung.
    final lines = m.toString().split('\n');
    final inBr = List<bool>.filled(lines.length + 1, false);
    final stack = <_Br>[];
    const pairs = {')': '(', ']': '[', '}': '{'};
    for (var li = 0; li < lines.length; li++) {
      inBr[li] = stack.isNotEmpty;
      final L = lines[li];
      for (var ci = 0; ci < L.length; ci++) {
        final ch = L[ci];
        if (ch == '(' || ch == '[' || ch == '{') {
          stack.add(_Br(ch, li + 1, ci + 1));
        } else if (ch == ')' || ch == ']' || ch == '}') {
          if (stack.isEmpty) {
            probs.add(Problem(file, li + 1, ci + 1, "Tanda '$ch' tidak punya pembuka"));
          } else {
            final o = stack.removeLast();
            if (o.ch != pairs[ch]) {
              probs.add(Problem(file, li + 1, ci + 1, "Tanda '$ch' tidak cocok dengan '${o.ch}' di baris ${o.line}"));
            }
          }
        }
      }
    }
    inBr[lines.length] = stack.isNotEmpty;
    for (final b in stack) {
      probs.add(Problem(file, b.line, b.col, "Tanda '${b.ch}' tidak ditutup"));
    }

    // 3) Baris logis: titik dua & indentasi.
    final indents = <int>[0];
    var expect = false;
    var expectLine = 0;
    var li = 0;
    while (li < lines.length) {
      if (lines[li].trim().isEmpty) {
        li++;
        continue;
      }
      final start = li;
      var end = li;
      var text = lines[li];
      while (end + 1 < lines.length && (inBr[end + 1] || text.trimRight().endsWith('\\'))) {
        end++;
        final tr = text.trimRight();
        final base = tr.endsWith('\\') ? tr.substring(0, tr.length - 1) : tr;
        text = '$base ${lines[end]}';
      }
      final raw = lines[start];
      final lead = raw.substring(0, raw.length - raw.trimLeft().length);
      if (lead.contains(' ') && lead.contains('\t')) {
        probs.add(Problem(file, start + 1, 1, 'Indentasi mencampur tab dan spasi', warning: true));
      }
      final ind = lead.replaceAll('\t', '        ').length;
      if (expect) {
        if (ind <= indents.last) {
          probs.add(Problem(file, start + 1, 1, 'Diharapkan blok yang diindentasi setelah ":"'));
        } else {
          indents.add(ind);
        }
        expect = false;
      } else if (ind > indents.last) {
        probs.add(Problem(file, start + 1, 1, 'Indentasi tidak terduga (unexpected indent)'));
        indents.add(ind);
      } else if (ind < indents.last) {
        while (indents.length > 1 && indents.last > ind) {
          indents.removeLast();
        }
        if (indents.last != ind) {
          probs.add(Problem(file, start + 1, 1, 'Indentasi tidak cocok dengan level sebelumnya'));
          indents.add(ind);
        }
      }

      final t = text.trim();
      if (_blockRe.hasMatch(t)) {
        var depth = 0;
        var colon = -1;
        for (var k = 0; k < t.length; k++) {
          final ch = t[k];
          if (ch == '(' || ch == '[' || ch == '{') {
            depth++;
          } else if (ch == ')' || ch == ']' || ch == '}') {
            depth--;
          } else if (ch == ':' && depth == 0) {
            colon = k;
            break;
          }
        }
        if (colon == -1) {
          probs.add(Problem(file, start + 1, t.length, "Diharapkan ':' di akhir pernyataan"));
        } else if (colon == t.length - 1) {
          expect = true;
          expectLine = start + 1;
        }
      }
      li = end + 1;
    }
    if (expect) {
      probs.add(Problem(file, expectLine, 1, 'Diharapkan blok yang diindentasi setelah ":"'));
    }
    probs.sort((a, b) => a.line.compareTo(b.line));
    return probs;
  }
}
