enum Lang { html, css, js, py, json, md, text }

Lang langOf(String path) {
  final name = path.split('/').last.split('\\').last.toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot < 0) return Lang.text;
  switch (name.substring(dot + 1)) {
    case 'html':
    case 'htm':
      return Lang.html;
    case 'css':
      return Lang.css;
    case 'js':
    case 'mjs':
    case 'cjs':
      return Lang.js;
    case 'py':
      return Lang.py;
    case 'json':
      return Lang.json;
    case 'md':
      return Lang.md;
    default:
      return Lang.text;
  }
}

class Problem {
  final String file;
  final int line;
  final int col;
  final String message;
  final bool warning;
  const Problem(this.file, this.line, this.col, this.message, {this.warning = false});
}

class CheckResult {
  final List<Problem> problems;
  final String? note;
  const CheckResult(this.problems, [this.note]);
}
