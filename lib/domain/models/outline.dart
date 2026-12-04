class OutlineItem {
  const OutlineItem({required this.level, required this.text, required this.anchor});

  final int level;
  final String text;
  final String anchor;

  String get indent => '  ' * (level - 1).clamp(0, 5);
}
