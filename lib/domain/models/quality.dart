/// 内容完整性等级：只降饱和、不隐藏（用户可关）。
enum Quality { ok, thin, stub, todo }

extension QualityX on Quality {
  String get label => switch (this) {
        Quality.ok => '完整',
        Quality.thin => '疑似占位',
        Quality.stub => '待补充',
        Quality.todo => '整理中',
      };

  /// 0..1，供 UI 做降饱和/角标。
  double get saturation => switch (this) {
        Quality.ok => 1.0,
        Quality.thin => 0.55,
        Quality.stub => 0.6,
        Quality.todo => 0.65,
      };

  bool get needsBadge => this != Quality.ok;
}

class QualityScore {
  const QualityScore({required this.level, required this.score, this.reason});

  final Quality level;

  /// 0..1，越高越完整。
  final double score;
  final String? reason;

  static const QualityScore good = QualityScore(level: Quality.ok, score: 1, reason: null);

  Map<String, dynamic> toJson() => {'level': level.name, 'score': score, 'reason': reason};

  factory QualityScore.fromJson(Map<String, dynamic> j) => QualityScore(
        level: Quality.values.firstWhere(
          (q) => q.name == j['level'],
          orElse: () => Quality.ok,
        ),
        score: (j['score'] as num?)?.toDouble() ?? 1,
        reason: j['reason'] as String?,
      );
}
