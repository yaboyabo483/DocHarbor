/// GitHub 锚点规则：标题纯文本 → 小写 → 去标点 → 空格转 '-' → 重名加 -1/-2。
/// 与 GitHub 的实际行为对齐（中文保留），因为一大批 README 直接跳 #中文标题。
class AnchorRegistry {
  final Map<String, int> _counts = {};

  void reset() => _counts.clear();

  String add(String headingText) {
    final base = slugify(headingText);
    final seen = _counts[base] ?? 0;
    _counts[base] = seen + 1;
    return seen == 0 ? base : '$base-$seen';
  }

  static String slugify(String headingText) {
    var s = stripInlineMarkdown(headingText).trim().toLowerCase();
    // 去掉代码反引号、链接语法残留、HTML 标签
    s = s.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '');
    // 允许：字母（含中文）、数字、空格、下划线、连字符；其余（含全角标点）一律删
    s = s.replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '');
    s = s.replaceAll(RegExp(r'\s+'), '-');
    s = s.replaceAll(RegExp('-{2,}'), '-');
    return s.replaceAll(RegExp(r'^-+|-+$'), '');
  }

  /// 把 `**粗体**`、`[文字](url)`、`` `代码` ``、`~~删除~~` 还原成纯文本。
  static String stripInlineMarkdown(String input) {
    var s = input;
    s = s.replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1) ?? '');
    s = s.replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1) ?? '');
    s = s.replaceAll(RegExp(r'`{1,3}'), '');
    s = s.replaceAll(RegExp(r'\*\*|__|~~'), '');
    s = s.replaceAll(RegExp(r'<[^>]+>'), '');
    return s;
  }
}

/// 从 markdown 里按 ATX 标题抽取 (level, text)，忽略围栏代码块内的伪标题。
List<({int level, String text, int line})> extractHeadings(String markdown) {
  final out = <({int level, String text, int line})>[];
  var inFence = false;
  String? fence;
  final lines = markdown.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final fenceMatch = RegExp(r'^\s{0,3}(```+|~~~+)').firstMatch(line);
    if (fenceMatch != null) {
      final marker = fenceMatch.group(1)!;
      if (!inFence) {
        inFence = true;
        fence = marker.substring(0, 3);
      } else if (marker.startsWith(fence!)) {
        inFence = false;
        fence = null;
      }
      continue;
    }
    if (inFence) continue;
    final m = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$').firstMatch(line);
    if (m != null) {
      out.add((level: m.group(1)!.length, text: m.group(2)!.trim(), line: i));
    }
  }
  return out;
}
