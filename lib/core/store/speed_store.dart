import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/models/speed_record.dart';
import '../io/logging.dart';
import 'db.dart';

class SpeedStore {
  SpeedStore(this._store);

  final Store _store;

  /// 一次测速 = 全量替换候选表（旧 IP 过期就不该继续占位）+ 追加一条历史。
  Future<void> saveRun(SpeedRun run) async {
    await _store.tx<void>(() async {
      for (final c in run.candidates) {
        if (!c.ok) continue;
        await _store.x(
          'INSERT OR REPLACE INTO speed_records(ip, monitors, tcp, tls, ttfb, loss, composite, score, chinaz, measured_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            Variable<String>(c.ip),
            Variable<String>(jsonEncode(c.monitors)),
            Variable<int>(c.tcpMs),
            Variable<int>(c.tlsMs),
            Variable<int>(c.ttfbMs),
            Variable<double>(c.loss),
            Variable<double>(c.compositeMs),
            Variable<double>(c.score),
            Variable<int>(c.chinazMs ?? 0),
            Variable<int>(run.at.millisecondsSinceEpoch),
          ],
        );
      }
      await _store.x(
        'INSERT INTO speed_history(recorded_at, best_ip, best_composite, payload) VALUES (?, ?, ?, ?)',
        [
          Variable<int>(run.at.millisecondsSinceEpoch),
          Variable<String>(run.best?.ip ?? ''),
          Variable<double>(run.best?.compositeMs ?? 0),
          Variable<String>(jsonEncode(run.toJson())),
        ],
      );
      await _store.x(
        'DELETE FROM speed_history WHERE id NOT IN (SELECT id FROM speed_history ORDER BY id DESC LIMIT 200)',
      );
    });
  }

  Future<SpeedRun?> latestRun() async {
    final rows = await _store.q(
      'SELECT payload FROM speed_history ORDER BY id DESC LIMIT 1',
    );
    if (rows.isEmpty) return null;
    return _decode(str(rows.first['payload']));
  }

  Future<List<SpeedRun>> history({int limit = 60}) async {
    final rows = await _store.q(
      'SELECT payload FROM speed_history ORDER BY id DESC LIMIT ?',
      [Variable<int>(limit)],
    );
    return rows.map((r) => _decode(str(r['payload']))).whereType<SpeedRun>().toList();
  }

  SpeedRun? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return SpeedRun.fromJson(decoded.cast<String, dynamic>());
    } catch (e) {
      Log.w('speed', '历史记录解析失败：$e');
      return null;
    }
  }

  /// 最近一次测速结果是否过期（默认 6h）。
  Future<bool> isStale({Duration ttl = const Duration(hours: 6)}) async {
    final run = await latestRun();
    if (run == null) return true;
    return DateTime.now().difference(run.at) > ttl;
  }

  Future<void> setActiveIp(String ip) => _meta('active_ip', ip);

  Future<String?> activeIp() => _metaGet('active_ip');

  /// 该 IP 上 TLS 握手验证通过的域名子集（证书 SAN 只覆盖部分域）。
  Future<void> setActiveHosts(List<String> hosts) => _meta('active_hosts', jsonEncode(hosts));

  Future<List<String>> activeHosts() async {
    final raw = await _metaGet('active_hosts');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded.whereType<String>().toList() : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> setLastPickAt(DateTime at) =>
      _meta('last_pick_at', at.millisecondsSinceEpoch.toString());

  Future<DateTime?> lastPickAt() async {
    final raw = await _metaGet('last_pick_at');
    final ms = int.tryParse(raw ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setTop3Streak(String ip, int streak) async {
    await _meta('top3_streak_ip', ip);
    await _meta('top3_streak', streak.toString());
  }

  Future<({String ip, int streak})> top3Streak() async {
    final ip = await _metaGet('top3_streak_ip') ?? '';
    final streak = int.tryParse(await _metaGet('top3_streak') ?? '0') ?? 0;
    return (ip: ip, streak: streak);
  }

  Future<void> _meta(String key, String value) async {
    await _store.x(
      'INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
      [Variable<String>(key), Variable<String>(value)],
    );
  }

  Future<String?> _metaGet(String key) async {
    final rows = await _store.q('SELECT value FROM meta WHERE key = ? LIMIT 1', [Variable<String>(key)]);
    return rows.isEmpty ? null : str(rows.first['value']);
  }
}
