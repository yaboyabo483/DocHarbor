import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/speed_record.dart';
import '../config/config_model.dart';
import '../io/logging.dart';
import '../net/ip_override_adapter.dart';
import '../net/ip_table.dart';
import '../store/speed_store.dart';
import 'engine.dart';
import 'scoring.dart';

/// 测速结果的应用与持久化集中在这里：
/// 引擎只负责"测"，这里决定"用哪个"，并负责把选择写进 Adapter。
class SpeedService extends ChangeNotifier {
  SpeedService({
    required this.store,
    required this.adapter,
    required this.probeDio,
    required AppConfig Function() config,
  }) : _config = config;

  final SpeedStore store;
  final IpOverrideAdapter adapter;
  final Dio probeDio;
  final AppConfig Function() _config;

  AppConfig get config => _config();

  SpeedRun? _lastRun;
  SpeedRun? get lastRun => _lastRun;

  String? _activeIp;
  String? get activeIp => _activeIp;

  bool _running = false;
  bool get running => _running;

  /// 并发调用共享同一次测速：用户从 Token 退回测速页时，页面会再次 run，
  /// 旧实现直接返回空结果，导致流程误判为"没有候选"。
  Future<SpeedRun>? _runInFlight;

  double? _progress;
  double? get progress => _progress;

  String? _lastMessage;
  String? get lastMessage => _lastMessage;

  final StreamController<SpeedEvent> _events = StreamController<SpeedEvent>.broadcast();

  /// 首次全屏测速页靠这个流做"实时日志 + 每个候选的完成行"。
  Stream<SpeedEvent> get events => _events.stream;

  List<SpeedCandidate> get ranked => _lastRun?.ranked ?? const [];

  /// 冷启动先恢复上次选择，保证第一个请求就走最优 IP。
  ///
  /// 用 2 秒预算验一次节点：活着就换上（通常几百毫秒），已经死了就不换，
  /// 避免每个请求都先撞一次墙、白等十几秒。
  Future<void> restore() async {
    _activeIp = await store.activeIp();
    final ip = _activeIp;
    if (ip != null && ip.isNotEmpty) {
      // 逐个域重新校验（含 api 的真实内容探测），证书/内容不对的域直接丢掉
      final saved = await store.activeHosts();
      final candidates = saved.isEmpty ? const ['github.com', 'api.github.com'] : saved;
      final okHosts = <String>[];
      for (final h in candidates) {
        if (await verifyHost(ip, h, timeout: const Duration(seconds: 3))) okHosts.add(h);
      }
      if (okHosts.isNotEmpty) {
        adapter.swap(IpTable(hostToIp: {for (final h in okHosts) h: ip}));
        await store.setActiveHosts(okHosts);
        Log.i('speed', '恢复上次节点 $ip（覆盖 ${okHosts.join(",")}）');
      } else {
        Log.w('speed', '上次节点 $ip 对已保存域名都不可用，本次直连');
        _activeIp = null;
      }
    }
    _lastRun = await store.latestRun();
    notifyListeners();
  }

  Future<SpeedRun?> loadLatest() async {
    _lastRun ??= await store.latestRun();
    return _lastRun;
  }

  Future<SpeedRun> run({bool withIcmp = true}) {
    final running = _runInFlight;
    if (running != null) return running;
    late final Future<SpeedRun> tracked;
    tracked = _runOnce(withIcmp: withIcmp).whenComplete(() {
      if (identical(_runInFlight, tracked)) _runInFlight = null;
    });
    _runInFlight = tracked;
    return tracked;
  }

  Future<SpeedRun> _runOnce({required bool withIcmp}) async {
    _running = true;
    _progress = 0;
    _lastMessage = '准备候选…';
    notifyListeners();

    final engine = SpeedEngine(dio: probeDio, config: config);
    final sub = engine.events.listen((e) {
      _lastMessage = e.message;
      if (e.total != null && e.total! > 0 && e.done != null) {
        _progress = (e.done! / e.total!).clamp(0, 1);
      }
      if (!_events.isClosed) _events.add(e);
      notifyListeners();
    });

    try {
      final run = await engine.run(withIcmp: withIcmp);
      _lastRun = run;
      await store.saveRun(run);
      _progress = 1;
      return run;
    } catch (e, st) {
      Log.e('speed', '测速失败', e, st);
      _lastMessage = '测速失败：$e';
      rethrow;
    } finally {
      await sub.cancel();
      await engine.dispose();
      _running = false;
      notifyListeners();
    }
  }

  /// 确认使用：立即生效（在途请求不受影响），并落库。
  ///
  /// 关键：一个 IP 不可能对所有域名都有效（证书 SAN 只覆盖部分域，内容也未必对）。
  /// 所以先对每个 GitHub 域名做一次 TLS + 内容校验，只有校验通过的域才写进覆盖表；
  /// 全部失败就保持直连，避免把每个请求都变成一次注定失败的握手。
  ///
  /// 返回真正生效的域名列表（空 = 直连）。
  Future<List<String>> apply(SpeedCandidate candidate) async {
    final verified = <String>[];
    try {
      final results = await Future.wait(
        IpTable.trackedHosts.map((host) async => (host, await verifyHost(candidate.ip, host))),
      ).timeout(const Duration(seconds: 10), onTimeout: () => const <(String, bool)>[]);
      for (final (host, ok) in results) {
        if (ok) verified.add(host);
      }
    } catch (e) {
      Log.w('speed', '节点校验失败，保持直连：$e');
    }
    verified.sort();

    final table = IpTable(hostToIp: {for (final h in verified) h: candidate.ip});
    adapter.swap(table);
    _activeIp = verified.isEmpty ? null : candidate.ip;
    await store.setActiveIp(_activeIp ?? '');
    await store.setActiveHosts(verified);
    await store.setLastPickAt(DateTime.now());
    Log.i(
      'speed',
      verified.isEmpty
          ? '节点 ${candidate.ip} 未通过任何域名校验，保持直连'
          : '应用节点 ${candidate.ip}（综合 ${candidate.compositeMs.round()}ms，覆盖 ${verified.join(",")}）',
    );
    notifyListeners();
    return verified;
  }

  /// 用目标域名做 SNI 握手，再对关键域做一次真实内容探测。
  ///
  /// 只握手不够：GitHub Pages 的 IP（185.199.x）持有 `*.github.com` 通配证书，
  /// 握手能过，但后端只服务静态页 —— 拿它当 api.github.com 用会一路 404。
  /// 所以 api / 网页这两个域必须真发一次请求并校验状态码与内容类型。
  static Future<bool> verifyHost(
    String ip,
    String host, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    Socket? raw;
    try {
      raw = await Socket.connect(ip, 443, timeout: timeout);
      final secure = await SecureSocket.secure(raw, host: host).timeout(timeout);
      await secure.close();
    } catch (_) {
      try {
        raw?.destroy();
      } catch (_) {}
      return false;
    }
    if (host == 'api.github.com' || host == 'github.com') {
      return _probeContent(ip, host, timeout);
    }
    return true;
  }

  /// 最小 HTTP/1.1 探测：只要状态行是 200 且不是 HTML 页面就算这个域真的可用。
  static Future<bool> _probeContent(String ip, String host, Duration timeout) async {
    SecureSocket? socket;
    try {
      final raw = await Socket.connect(ip, 443, timeout: timeout);
      socket = await SecureSocket.secure(raw, host: host).timeout(timeout);
      final path = host == 'api.github.com' ? '/zen' : '/robots.txt';
      socket.write(
        'GET $path HTTP/1.1\r\n'
        'Host: $host\r\n'
        'User-Agent: DocHarbor\r\n'
        'Accept: */*\r\n'
        'Connection: close\r\n\r\n',
      );
      await socket.flush();

      final buf = StringBuffer();
      // 只读到响应头就停：等服务器关连接在网络差时可能永久挂住，按钮看起来就"没反应"
      await for (final chunk in socket.timeout(timeout)) {
        buf.write(String.fromCharCodes(chunk));
        if (buf.length > 4096 || buf.toString().contains('\r\n\r\n')) break;
      }
      final text = buf.toString();
      final okStatus = text.startsWith('HTTP/1.1 200') || text.startsWith('HTTP/1.0 200');
      final html = text.contains('<!DOCTYPE html') || text.contains('<html');
      return okStatus && !html;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<void> clear() async {
    adapter.swap(const IpTable());
    _activeIp = null;
    await store.setActiveIp('');
    await store.setActiveHosts(const []);
    notifyListeners();
  }

  /// 跳过：保持直连 / 现有节点，只记时间戳（避免同一结果反复打扰）。
  Future<void> skip() async {
    await store.setLastPickAt(DateTime.now());
  }

  /// 后台静默测速后的切换判定，返回是否建议切换。
  Future<SwitchDecision> decide(SpeedCandidate? current, List<SpeedCandidate> ranked) async {
    final streak = await store.top3Streak();
    final top3 = ranked.take(3).map((c) => c.ip).toList();
    final best = ranked.isEmpty ? '' : ranked.first.ip;
    final nextStreak = top3.contains(best) ? (streak.ip == best ? streak.streak + 1 : 1) : 0;
    await store.setTop3Streak(best, nextStreak);

    return const SwitchPolicy().decide(
      current: current,
      ranked: ranked,
      candidateTop3Streak: nextStreak,
    );
  }

  SpeedCandidate? get currentCandidate {
    final ip = _activeIp;
    if (ip == null || ip.isEmpty) return null;
    for (final c in ranked) {
      if (c.ip == ip) return c;
    }
    return null;
  }

  String get chipLabel {
    final ip = _activeIp;
    if (ip == null || ip.isEmpty) return '直连';
    final c = currentCandidate;
    if (c == null) return ip;
    return '${c.compositeMs.round()}ms';
  }
}
