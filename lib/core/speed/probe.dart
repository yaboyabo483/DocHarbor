import 'dart:async';
import 'dart:io';

/// 单候选探测。所有 GitHub 请求的实际路径都由这里先量出来：
/// TCP → TLS（以原域名握手，等价于 SAN 校验）→ 真实 HEAD 的 TTFB。
class ProbeResult {
  const ProbeResult({
    required this.ip,
    this.tcpMs = 0,
    this.tlsMs = 0,
    this.ttfbMs = 0,
    this.loss = 0,
    this.ok = false,
    this.error,
    this.icmpMs,
  });

  final String ip;
  final int tcpMs;
  final int tlsMs;
  final int ttfbMs;
  final double loss;
  final bool ok;
  final String? error;

  /// ICMP 仅展示：Windows 下 raw socket 要管理员，改用系统 ping 命令，不参与评分。
  final int? icmpMs;
}

const String kProbeHost = 'github.com';

List<int> _sorted(List<int> v) => List<int>.of(v)..sort();

int? _median(List<int> samples) {
  if (samples.isEmpty) return null;
  final s = _sorted(samples);
  return s[s.length ~/ 2];
}

/// 探测一个 IP。TCP 连 4 次（同时得到丢包率与中位数），保留一个连接继续走 TLS。
Future<ProbeResult> probeCandidate(
  String ip, {
  String host = kProbeHost,
  int timeoutMs = 8000,
  int attempts = 4,
}) async {
  final tcpSamples = <int>[];
  Socket? keep;
  var success = 0;

  for (var i = 0; i < attempts; i++) {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(
        ip,
        443,
        timeout: Duration(milliseconds: timeoutMs),
      );
      sw.stop();
      success++;
      tcpSamples.add(sw.elapsedMilliseconds);
      if (keep == null) {
        keep = socket;
      } else {
        socket.destroy();
      }
    } catch (_) {
      // 单次失败计入丢包，不中断整轮
    }
    if (i < attempts - 1) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  if (success == 0 || keep == null) {
    return ProbeResult(ip: ip, loss: 1, ok: false, error: 'TCP 443 不可达');
  }

  final loss = (attempts - success) / attempts;
  final tcpMs = _median(tcpSamples) ?? 0;

  // host 传原域名，dart:io 会按 RFC 6125 用该域名的 SAN 校验证书；
  // 校验失败即握手异常，天然满足"SAN 必须覆盖目标域名，否则淘汰"。
  SecureSocket? secure;
  final tlsSw = Stopwatch()..start();
  try {
    secure = await SecureSocket.secure(keep, host: host)
        .timeout(Duration(milliseconds: timeoutMs));
    tlsSw.stop();
  } catch (e) {
    keep.destroy();
    return ProbeResult(ip: ip, tcpMs: tcpMs, loss: loss, ok: false, error: 'TLS 握手失败：$e');
  }

  final tlsMs = tlsSw.elapsedMilliseconds;
  final ttfbSw = Stopwatch()..start();
  final firstByte = Completer<int>();

  late final StreamSubscription<List<int>> sub;
  sub = secure.listen(
    (data) {
      if (!firstByte.isCompleted) firstByte.complete(ttfbSw.elapsedMilliseconds);
    },
    onError: (Object e) {
      if (!firstByte.isCompleted) firstByte.complete(-1);
    },
    onDone: () {
      if (!firstByte.isCompleted) firstByte.complete(-1);
    },
    cancelOnError: true,
  );

  try {
    secure.write(
      'HEAD / HTTP/1.1\r\nHost: $host\r\n'
      'User-Agent: DocHarbor/1.0 (+portable reader)\r\n'
      'Accept: */*\r\nConnection: close\r\n\r\n',
    );
    await secure.flush().timeout(Duration(milliseconds: timeoutMs));
  } catch (e) {
    await sub.cancel();
    secure.destroy();
    return ProbeResult(ip: ip, tcpMs: tcpMs, tlsMs: tlsMs, loss: loss, ok: false, error: 'HEAD 发送失败：$e');
  }

  final ttfb = await firstByte.future.timeout(
    Duration(milliseconds: timeoutMs),
    onTimeout: () => -1,
  );

  await sub.cancel();
  secure.destroy();

  if (ttfb <= 0) {
    return ProbeResult(ip: ip, tcpMs: tcpMs, tlsMs: tlsMs, loss: loss, ok: false, error: 'TTFB 超时');
  }

  return ProbeResult(ip: ip, tcpMs: tcpMs, tlsMs: tlsMs, ttfbMs: ttfb, loss: loss, ok: true);
}

/// 用系统 ping 命令补一个 ICMP 参考值（只展示）。失败返回 null，绝不阻塞测速。
Future<int?> icmpPing(String ip, {int timeoutMs = 1200}) async {
  try {
    final isWin = Platform.isWindows;
    final args = isWin
        ? ['-n', '1', '-w', '$timeoutMs', ip]
        : ['-c', '1', '-W', '${(timeoutMs / 1000).ceil()}', ip];
    final r = await Process.run('ping', args, stdoutEncoding: null, stderrEncoding: null)
        .timeout(Duration(milliseconds: timeoutMs + 600));
    final text = String.fromCharCodes((r.stdout as List<int>? ?? const []));
    final m = RegExp(r'(?:time|时间)[=<]\s*(\d+)\s*ms', caseSensitive: false).firstMatch(text);
    return m == null ? null : int.tryParse(m.group(1)!);
  } catch (_) {
    return null;
  }
}
