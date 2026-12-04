import '../../domain/models/quality.dart';

/// 内容完整性启发式（§3.4）：只做降饱和与角标，绝不隐藏。
class QualityDetector {
  static final RegExp _todoKeywords = RegExp(
    r'todo|fixme|待整理|待补充|测试版|施工中|占位|wip|coming soon|整理中',
    caseSensitive: false,
  );

  static QualityScore score(String markdown) {
    final prose = _stripFences(markdown);
    final words = _wordCount(prose);
    final paragraphs = _paragraphCount(prose);

    // 只有标题、没有正文段落，比"字数少"更具体，先判它。
    if (paragraphs == 0) {
      return const QualityScore(level: Quality.stub, score: 0.35, reason: '只有标题，没有正文段落');
    }
    if (words < 50) {
      return QualityScore(
        level: Quality.thin,
        score: (words / 50).clamp(0.05, 0.5),
        reason: '正文仅 $words 字，疑似占位',
      );
    }
    if (_todoKeywords.hasMatch(prose)) {
      return const QualityScore(level: Quality.todo, score: 0.6, reason: '含待整理/TODO 标记');
    }
    return QualityScore(level: Quality.ok, score: (words / 600).clamp(0.6, 1.0));
  }

  /// 中文按字计，拉丁按词计——混排资料库的真实字数。
  static int _wordCount(String text) {
    final cjk = RegExp(r'[\u4e00-\u9fff]').allMatches(text).length;
    final latin = RegExp(r"[A-Za-z][A-Za-z0-9'-]*").allMatches(text).length;
    return cjk + latin;
  }

  static int _paragraphCount(String text) {
    var count = 0;
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      if (t.startsWith('#')) continue;
      if (t.startsWith('---') || t.startsWith('***')) continue;
      if (t.startsWith('|') && t.replaceAll(RegExp(r'[|\-:\s]'), '').isEmpty) continue;
      if (t.startsWith('>')) {
        count++;
        continue;
      }
      if (t.length < 2) continue;
      count++;
    }
    return count;
  }

  static String _stripFences(String markdown) {
    final out = <String>[];
    var inFence = false;
    for (final line in markdown.split('\n')) {
      final m = RegExp(r'^\s{0,3}(```+|~~~+)').firstMatch(line);
      if (m != null) {
        inFence = !inFence;
        continue;
      }
      if (inFence) continue;
      out.add(line);
    }
    return out.join('\n');
  }
}
