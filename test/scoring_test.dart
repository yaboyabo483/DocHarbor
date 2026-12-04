import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/speed/scoring.dart';
import 'package:docharbor/domain/models/speed_record.dart';

SpeedCandidate _c(String ip, double composite, {int tcp = 60, int tls = 90, int ttfb = 300, double loss = 0}) =>
    SpeedCandidate(
      ip: ip,
      tcpMs: tcp,
      tlsMs: tls,
      ttfbMs: ttfb,
      loss: loss,
      compositeMs: composite,
      score: Scoring.score(composite),
      ok: true,
      tlsOk: true,
    );

void main() {
  test('丢包映射：0%→0ms，30%→300ms，线性', () {
    expect(Scoring.lossDelayMs(0), 0);
    expect(Scoring.lossDelayMs(0.15), closeTo(150, 0.01));
    expect(Scoring.lossDelayMs(0.30), closeTo(300, 0.01));
    expect(Scoring.lossDelayMs(0.60), closeTo(300, 0.01)); // 超出被夹住
  });

  test('综合延迟 = 0.35tcp + 0.30tls + 0.25ttfb + 0.10丢包', () {
    final v = Scoring.compositeMs(tcpMs: 100, tlsMs: 200, ttfbMs: 400, loss: 0.15);
    // 35 + 60 + 100 + 15 = 210
    expect(v, closeTo(210, 0.001));
  });

  test('安全场景：TCP 100/TLS 200/TTFB 400/丢包 15%', () {
    expect(Scoring.score(210), closeTo(1 / 211, 1e-9));
  });

  test('丢包 >30% 或 TLS 失败淘汰', () {
    expect(Scoring.eliminated(loss: 0.31, tlsOk: true, tcpOk: true), isTrue);
    expect(Scoring.eliminated(loss: 0, tlsOk: false, tcpOk: true), isTrue);
    expect(Scoring.eliminated(loss: 0.2, tlsOk: true, tcpOk: true), isFalse);
  });

  test('排名按综合延迟升序', () {
    final ranked = Scoring.rank([
      _c('1.1.1.1', 300),
      _c('2.2.2.2', 120),
      _c('3.3.3.3', 210),
    ]);
    expect(ranked.map((e) => e.ip).toList(), ['2.2.2.2', '3.3.3.3', '1.1.1.1']);
  });

  test('同 IP 多监测点合并、chinaz 取最小', () {
    final merged = Scoring.mergeByIp([
      const SpeedCandidate(ip: '9.9.9.9', monitors: ['香港'], chinazMs: 700, compositeMs: 100, ok: true),
      const SpeedCandidate(ip: '9.9.9.9', monitors: ['上海'], chinazMs: 320, compositeMs: 120, ok: true),
    ]);
    // 合并后保留更优指标，名称合并
    final only = merged.single;
    expect(only.monitors.length, 2);
    expect(only.chinazMs, 320);
    expect(only.compositeMs, 100);
  });

  group('切换防抖', () {
    const policy = SwitchPolicy();

    test('首次直接选定', () {
      final d = policy.decide(current: null, ranked: [_c('1.1.1.1', 100)], candidateTop3Streak: 0);
      expect(d.shouldSwitch, isTrue);
    });

    test('提升不足 15% 保持现状', () {
      final d = policy.decide(
        current: _c('1.1.1.1', 100),
        ranked: [_c('2.2.2.2', 90)],
        candidateTop3Streak: 5,
      );
      expect(d.shouldSwitch, isFalse);
      expect(d.reason, contains('未超过阈值'));
    });

    test('提升足够但只进过一次前 3，仍不切', () {
      final d = policy.decide(
        current: _c('1.1.1.1', 200),
        ranked: [_c('2.2.2.2', 100)],
        candidateTop3Streak: 1,
      );
      expect(d.shouldSwitch, isFalse);
      expect(d.reason, contains('连续'));
    });

    test('连续两次前 3 且提升 >15% 才切', () {
      final d = policy.decide(
        current: _c('1.1.1.1', 200),
        ranked: [_c('2.2.2.2', 100)],
        candidateTop3Streak: 2,
      );
      expect(d.shouldSwitch, isTrue);
      expect(d.target?.ip, '2.2.2.2');
    });
  });
}
