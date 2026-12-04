import 'dart:math' as math;

import '../../domain/models/speed_record.dart';

/// 综合延迟公式（§4.2）：
/// 综合 = 0.35·TCP + 0.30·TLS + 0.25·TTFB + 0.10·丢包映射
/// 丢包映射：0% → 0ms，30% → 300ms，线性；>30% 直接淘汰。
class Scoring {
  const Scoring._();

  static const double wTcp = 0.35;
  static const double wTls = 0.30;
  static const double wTtfb = 0.25;
  static const double wLoss = 0.10;

  static const double lossEliminate = 0.30;
  static const double lossToMsAtMax = 300;

  static double lossDelayMs(double loss) {
    final l = loss.clamp(0.0, lossEliminate);
    return (l / lossEliminate) * lossToMsAtMax;
  }

  static double compositeMs({
    required double tcpMs,
    required double tlsMs,
    required double ttfbMs,
    required double loss,
  }) =>
      wTcp * tcpMs + wTls * tlsMs + wTtfb * ttfbMs + wLoss * lossDelayMs(loss);

  /// score 只用于持久化排序，越高越好。
  static double score(double compositeMs) => 1 / (1 + compositeMs);

  static bool eliminated({required double loss, required bool tlsOk, required bool tcpOk}) =>
      !tcpOk || !tlsOk || loss > lossEliminate;

  /// 合并多监测点同 IP：保留一份指标，合并名称，chinaz 取最小值。
  static List<SpeedCandidate> mergeByIp(Iterable<SpeedCandidate> raw) {
    final map = <String, SpeedCandidate>{};
    for (final c in raw) {
      final prev = map[c.ip];
      if (prev == null) {
        map[c.ip] = c;
        continue;
      }
      final monitors = <String>{...prev.monitors, ...c.monitors}.toList();
      final chinaz = [if (prev.chinazMs != null) prev.chinazMs!, if (c.chinazMs != null) c.chinazMs!];
      final better = c.compositeMs > 0 && (prev.compositeMs <= 0 || c.compositeMs < prev.compositeMs);
      final base = better ? c : prev;
      map[c.ip] = base.copyWith(
        monitors: monitors,
        chinazMs: chinaz.isEmpty ? null : chinaz.reduce(math.min),
      );
    }
    return map.values.toList();
  }

  static List<SpeedCandidate> rank(List<SpeedCandidate> raw) {
    final list = mergeByIp(raw.where((c) => c.ok)).toList()
      ..sort((a, b) {
        final c = a.compositeMs.compareTo(b.compositeMs);
        return c != 0 ? c : a.ip.compareTo(b.ip);
      });
    return list;
  }
}

/// 切换闸门：连续两次进前 3，且比当前快 >15%，否则保持现状（防抖）。
class SwitchDecision {
  const SwitchDecision({required this.shouldSwitch, required this.reason, this.target});

  final bool shouldSwitch;
  final String reason;
  final SpeedCandidate? target;
}

class SwitchPolicy {
  const SwitchPolicy({this.tolerance = 0.15, this.requiredTopStreak = 2});

  final double tolerance;
  final int requiredTopStreak;

  SwitchDecision decide({
    required SpeedCandidate? current,
    required List<SpeedCandidate> ranked,
    required int candidateTop3Streak,
  }) {
    if (ranked.isEmpty) {
      return const SwitchDecision(shouldSwitch: false, reason: '没有可用候选');
    }
    final best = ranked.first;
    if (current == null) {
      return SwitchDecision(shouldSwitch: true, reason: '首次选定', target: best);
    }
    if (current.ip == best.ip) {
      return SwitchDecision(shouldSwitch: false, reason: '当前已是最优', target: best);
    }
    final improve = (current.compositeMs - best.compositeMs) / current.compositeMs;
    if (improve <= tolerance) {
      return SwitchDecision(
        shouldSwitch: false,
        reason: '提升 ${(improve * 100).toStringAsFixed(1)}% 未超过阈值，保持现状',
        target: best,
      );
    }
    if (candidateTop3Streak < requiredTopStreak) {
      return SwitchDecision(
        shouldSwitch: false,
        reason: '候选需连续 $requiredTopStreak 次进入前 3（当前 $candidateTop3Streak）',
        target: best,
      );
    }
    return SwitchDecision(shouldSwitch: true, reason: '优于当前 ${(improve * 100).toStringAsFixed(1)}%', target: best);
  }
}
