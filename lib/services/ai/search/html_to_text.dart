// 极简 HTML → 可读文本：照搬 Proma web-tools/html-to-text.ts。
const _entities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'ldquo': '“',
  'rdquo': '”',
  'lsquo': '‘',
  'rsquo': '’',
  'hellip': '…',
  'mdash': '—',
  'ndash': '–',
  'middot': '·',
  'copy': '©',
  'reg': '®',
  'yen': '¥',
  'times': '×',
};

String decodeEntities(String s) => s.replaceAllMapped(RegExp(r'&(#x[0-9a-f]+|#\d+|[a-z]+);', caseSensitive: false), (m) {
  final code = m.group(1)!;
  if (code.startsWith('#')) {
    final hex = code.length > 1 && (code[1] == 'x' || code[1] == 'X');
    final n = int.tryParse(hex ? code.substring(2) : code.substring(1), radix: hex ? 16 : 10);
    return n != null && n > 0 && n < 0x110000 ? String.fromCharCode(n) : m.group(0)!;
  }
  return _entities[code.toLowerCase()] ?? m.group(0)!;
});

String extractTitle(String html) {
  final m = RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(html);
  return m == null ? '' : decodeEntities(m.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim());
}

String htmlToText(String html) {
  RegExp re(String p) => RegExp(p, caseSensitive: false);
  var s = html;
  s = s.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  s = s.replaceAll(re(r'<(script|style|noscript|svg|template|iframe|head|canvas|form|button|select)\b[\s\S]*?</\1>'), '');
  s = s.replaceAll(re(r'<(nav|footer|aside)\b[\s\S]*?</\1>'), '\n');
  final main = re(r'<article\b[\s\S]*?</article>').firstMatch(s)?.group(0) ?? re(r'<main\b[\s\S]*?</main>').firstMatch(s)?.group(0);
  if (main != null && main.length > 500) s = main;
  s = s.replaceAllMapped(
    re(r'<h([1-6])[^>]*>([\s\S]*?)</h\1>'),
    (m) => '\n\n${'#' * int.parse(m.group(1)!)} ${m.group(2)!.replaceAll(RegExp(r'<[^>]+>'), '').trim()}\n\n',
  );
  s = s.replaceAll(re(r'<li[^>]*>'), '\n- ');
  s = s.replaceAll(re(r'<(br|hr)\s*/?>'), '\n');
  s = s.replaceAll(re(r'</(p|div|section|article|ul|ol|table|blockquote|pre|header|main)>'), '\n\n');
  s = s.replaceAll(re(r'</(tr)>'), '\n');
  s = s.replaceAll(re(r'</(td|th)>'), ' | ');
  s = s.replaceAllMapped(re(r'<a\b[^>]*>([\s\S]*?)</a>'), (m) => m.group(1)!);
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = decodeEntities(s);
  s = s.replaceAll(RegExp('[ \t\f\v\u00a0]+'), ' ');
  s = s.split('\n').map((l) => l.trim()).join('\n');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}
