import 'anchor.dart';

/// 长文按标题切块，逐块交给 MarkdownBody 渲染。
/// 500KB 的单篇 README 如果整体渲染会一次性建出上万个 widget，这里保证只有可视块在树上。
class MdBlock {
  const MdBlock({
    required this.level,
    required this.anchor,
    required this.title,
    required this.source,
    required this.startLine,
  });

  final int level;
  final String anchor;
  final String title;
  final String source;
  final int startLine;

  bool get isHeading => level > 0;
}

class BlockSplitter {
  /// splitLevel=2：一级/二级标题都起新块，块内保留三级以下标题。
  static List<MdBlock> split(String markdown, {int splitLevel = 2}) {
    if (markdown.trim().isEmpty) return const [];
    final lines = markdown.split('\n');

    // 先按出现顺序给所有标题定锚点，保证与 GitHub 的重名编号一致。
    final registry = AnchorRegistry();
    final headingAt = <int, ({int level, String text, String anchor})>{};
    var inFence = false;
    String? fence;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final fm = RegExp(r'^\s{0,3}(```+|~~~+)').firstMatch(line);
      if (fm != null) {
        final marker = fm.group(1)!;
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
      final hm = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$').firstMatch(line);
      if (hm != null) {
        final text = hm.group(2)!.trim();
        headingAt[i] = (level: hm.group(1)!.length, text: text, anchor: registry.add(text));
      }
    }

    final blocks = <MdBlock>[];
    var start = 0;
    var currentLevel = 0;
    var currentAnchor = '';
    var currentTitle = '';

    void flush(int endExclusive) {
      if (endExclusive <= start) return;
      final source = lines.sublist(start, endExclusive).join('\n');
      if (source.trim().isEmpty) return;
      blocks.add(
        MdBlock(
          level: currentLevel,
          anchor: currentAnchor,
          title: currentTitle,
          source: source,
          startLine: start,
        ),
      );
    }

    for (var i = 0; i < lines.length; i++) {
      final h = headingAt[i];
      if (h == null || h.level > splitLevel) continue;
      if (i == start) {
        // 块以标题开头，把锚点挂到本块
        currentLevel = h.level;
        currentAnchor = h.anchor;
        currentTitle = h.text;
        continue;
      }
      flush(i);
      start = i;
      currentLevel = h.level;
      currentAnchor = h.anchor;
      currentTitle = h.text;
    }
    flush(lines.length);

    if (blocks.isEmpty) {
      blocks.add(
        MdBlock(level: 0, anchor: '', title: '', source: markdown, startLine: 0),
      );
    }
    return blocks;
  }

  /// 文内目录：所有标题（含块内子标题），供右侧面板跳转。
  static List<({int level, String text, String anchor})> outline(String markdown) {
    final registry = AnchorRegistry();
    return extractHeadings(markdown)
        .map((h) => (level: h.level, text: h.text, anchor: registry.add(h.text)))
        .toList();
  }
}
