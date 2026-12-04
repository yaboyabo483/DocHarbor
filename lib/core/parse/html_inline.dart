/// 这些资料库的 README 里混着少量内联 HTML（实测 `<strong>` 428 处、`<img>` 55 处）。
/// flutter_markdown 不解析 HTML，所以先把常见标签降级成 Markdown 再渲染。
/// 只处理围栏代码块之外的内容——代码里的 HTML 是字面量。
library;

final RegExp _fence = RegExp(r'^\s{0,3}(```+|~~~+)');
final RegExp _img = RegExp(r"""<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["'][^>]*>""", caseSensitive: false);
final RegExp _imgAlt = RegExp(r"""\balt\s*=\s*["']([^"']*)["']""", caseSensitive: false);
final RegExp _br = RegExp(r'<br\s*/?>', caseSensitive: false);
final RegExp _anchor = RegExp(
  r"""<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>""",
  caseSensitive: false,
  dotAll: true,
);
final RegExp _anyTag = RegExp(r'</?[a-zA-Z][^>]*>');

/// 成对标签 → Markdown，按顺序替换。
final List<(RegExp, String Function(Match))> _pairs = [
  (
    RegExp(r'<code\b[^>]*>(.*?)</code>', caseSensitive: false, dotAll: true),
    (m) => '`${m.group(1) ?? ''}`',
  ),
  (
    RegExp(r'<(strong|b)\b[^>]*>(.*?)</\1>', caseSensitive: false, dotAll: true),
    (m) => '**${m.group(2) ?? ''}**',
  ),
  (
    RegExp(r'<(em|i)\b[^>]*>(.*?)</\1>', caseSensitive: false, dotAll: true),
    (m) => '*${m.group(2) ?? ''}*',
  ),
  (
    RegExp(r'<(del|s|strike)\b[^>]*>(.*?)</\1>', caseSensitive: false, dotAll: true),
    (m) => '~~${m.group(2) ?? ''}~~',
  ),
];

/// 一行内的 HTML → Markdown。
String _convertInline(String line) {
  var s = line;

  // <img src="图片/a.png" width="640"> → ![](图片/a.png)
  s = s.replaceAllMapped(_img, (m) {
    final src = (m.group(1) ?? '').trim();
    if (src.isEmpty) return '';
    final alt = _imgAlt.firstMatch(m.group(0)!)?.group(1) ?? '';
    return '![$alt]($src)';
  });

  s = s.replaceAll(_br, '\n');

  // 跑两遍，处理 <strong><em>x</em></strong> 这类简单嵌套
  for (var pass = 0; pass < 2; pass++) {
    for (final (re, build) in _pairs) {
      s = s.replaceAllMapped(re, build);
    }
  }

  s = s.replaceAllMapped(_anchor, (m) => '[${m.group(2) ?? ''}](${m.group(1)})');

  // 剩下的标签（div/p/span/font/center…）去掉，保留文本
  return s.replaceAll(_anyTag, '');
}

/// 整篇转换：跳过围栏代码块。
String htmlToMarkdown(String markdown) {
  if (!markdown.contains('<')) return markdown;
  final out = <String>[];
  var inFence = false;
  String? fence;
  for (final line in markdown.split('\n')) {
    final m = _fence.firstMatch(line);
    if (m != null) {
      final marker = m.group(1)!;
      if (!inFence) {
        inFence = true;
        fence = marker.substring(0, 3);
      } else if (marker.startsWith(fence!)) {
        inFence = false;
        fence = null;
      }
      out.add(line);
      continue;
    }
    out.add(inFence ? line : _convertInline(line));
  }
  return out.join('\n');
}

/// 标题/纯文本场景：只去标签，保留文字。
String stripHtml(String text) => text.replaceAll(_anyTag, '');
