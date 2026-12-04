import 'dart:async';
import 'dart:isolate';

import 'probe.dart';

/// 测速全在 Isolate 里跑：16 并发 + 8s 总超时，主线程只管收结果。
/// 候选按 deadline 切片，到点直接放弃剩余候选，避免拖住启动流程。
Future<List<ProbeResult>> probeBatch(
  List<String> ips, {
  String host = kProbeHost,
  int timeoutMs = 8000,
  int concurrency = 16,
}) async {
  if (ips.isEmpty) return const [];
  final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
  return Isolate.run(() => _runPool(ips, host, timeoutMs, concurrency, deadline));
}

Future<List<ProbeResult>> _runPool(
  List<String> ips,
  String host,
  int timeoutMs,
  int concurrency,
  DateTime deadline,
) async {
  final results = <ProbeResult>[];
  final queue = List<String>.of(ips);
  var index = 0;
  final perProbe = timeoutMs;

  Future<void> worker() async {
    while (true) {
      if (DateTime.now().isAfter(deadline)) return;
      final i = index++;
      if (i >= queue.length) return;
      final ip = queue[i];
      try {
        final r = await probeCandidate(
          ip,
          host: host,
          timeoutMs: perProbe,
        ).timeout(Duration(milliseconds: perProbe));
        results.add(r);
      } catch (e) {
        results.add(ProbeResult(ip: ip, ok: false, error: '$e'));
      }
    }
  }

  final n = concurrency.clamp(1, 16);
  await Future.wait(List<Future<void>>.generate(n < queue.length ? n : queue.length, (_) => worker()));
  return results;
}
