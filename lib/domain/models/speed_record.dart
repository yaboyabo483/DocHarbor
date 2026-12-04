/// 测速结果模型。chinaz 原始值只作参考展示，不参与评分。
class SpeedCandidate {
  const SpeedCandidate({
    required this.ip,
    this.monitors = const [],
    this.tcpMs = 0,
    this.tlsMs = 0,
    this.ttfbMs = 0,
    this.loss = 0,
    this.compositeMs = 0,
    this.score = 0,
    this.chinazMs,
    this.tlsOk = false,
    this.ok = false,
    this.error,
    this.icmpMs,
  });

  final String ip;
  final List<String> monitors;
  final int tcpMs;
  final int tlsMs;
  final int ttfbMs;

  /// 0..1
  final double loss;
  final double compositeMs;
  final double score;
  final int? chinazMs;
  final bool tlsOk;
  final bool ok;
  final String? error;

  /// 仅展示，不参与评分。
  final int? icmpMs;

  String get monitorLabel {
    if (monitors.isEmpty) return ip;
    if (monitors.length == 1) return '${monitors.first} · $ip';
    return '${monitors.join(' / ')} · $ip';
  }

  SpeedCandidate copyWith({
    List<String>? monitors,
    int? tcpMs,
    int? tlsMs,
    int? ttfbMs,
    double? loss,
    double? compositeMs,
    double? score,
    int? chinazMs,
    bool? tlsOk,
    bool? ok,
    String? error,
    int? icmpMs,
  }) =>
      SpeedCandidate(
        ip: ip,
        monitors: monitors ?? this.monitors,
        tcpMs: tcpMs ?? this.tcpMs,
        tlsMs: tlsMs ?? this.tlsMs,
        ttfbMs: ttfbMs ?? this.ttfbMs,
        loss: loss ?? this.loss,
        compositeMs: compositeMs ?? this.compositeMs,
        score: score ?? this.score,
        chinazMs: chinazMs ?? this.chinazMs,
        tlsOk: tlsOk ?? this.tlsOk,
        ok: ok ?? this.ok,
        error: error ?? this.error,
        icmpMs: icmpMs ?? this.icmpMs,
      );

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'monitors': monitors,
        'tcp': tcpMs,
        'tls': tlsMs,
        'ttfb': ttfbMs,
        'loss': loss,
        'composite': compositeMs,
        'score': score,
        'chinaz': chinazMs,
        'tlsOk': tlsOk,
        'ok': ok,
        'error': error,
        'icmp': icmpMs,
      };

  factory SpeedCandidate.fromJson(Map<String, dynamic> j) => SpeedCandidate(
        ip: j['ip'] as String? ?? '',
        monitors: (j['monitors'] as List?)?.whereType<String>().toList() ?? const [],
        tcpMs: (j['tcp'] as num?)?.toInt() ?? 0,
        tlsMs: (j['tls'] as num?)?.toInt() ?? 0,
        ttfbMs: (j['ttfb'] as num?)?.toInt() ?? 0,
        loss: (j['loss'] as num?)?.toDouble() ?? 0,
        compositeMs: (j['composite'] as num?)?.toDouble() ?? 0,
        score: (j['score'] as num?)?.toDouble() ?? 0,
        chinazMs: (j['chinaz'] as num?)?.toInt(),
        tlsOk: j['tlsOk'] as bool? ?? false,
        ok: j['ok'] as bool? ?? false,
        error: j['error'] as String?,
        icmpMs: (j['icmp'] as num?)?.toInt(),
      );
}

/// 一次完整测速的产物，落库后 6h 内可直接重开选择框。
class SpeedRun {
  const SpeedRun({required this.at, required this.candidates, required this.sourceNote});

  final DateTime at;
  final List<SpeedCandidate> candidates;
  final String sourceNote;

  List<SpeedCandidate> get ranked {
    final list = candidates.where((c) => c.ok).toList()
      ..sort((a, b) {
        final c = a.compositeMs.compareTo(b.compositeMs);
        return c != 0 ? c : a.ip.compareTo(b.ip);
      });
    return list;
  }

  SpeedCandidate? get best => ranked.isEmpty ? null : ranked.first;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'note': sourceNote,
        'candidates': candidates.map((c) => c.toJson()).toList(),
      };

  factory SpeedRun.fromJson(Map<String, dynamic> j) => SpeedRun(
        at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
        sourceNote: j['note'] as String? ?? '',
        candidates: (j['candidates'] as List?)
                ?.whereType<Map>()
                .map((e) => SpeedCandidate.fromJson(e.cast<String, dynamic>()))
                .toList() ??
            const [],
      );
}

/// 选择框一行：在候选基础上加 recommended / 是否当前生效。
class NodeCandidate {
  const NodeCandidate({required this.candidate, this.recommended = false, this.active = false});

  final SpeedCandidate candidate;
  final bool recommended;
  final bool active;

  String get ip => candidate.ip;
  double get compositeMs => candidate.compositeMs;
}
