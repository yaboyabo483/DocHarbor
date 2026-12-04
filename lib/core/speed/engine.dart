import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import '../config/config_model.dart';
import '../io/logging.dart';
import '../../domain/models/speed_record.dart';
import 'ip_source.dart';
import 'probe.dart';
import 'probe_isolate.dart';
import 'scoring.dart';
import 'sources/builtin_cidr.dart';
import 'sources/chinaz_source.dart';
import 'sources/user_hosts_source.dart';

typedef SpeedLog = void Function(String line);

class SpeedEvent {
  const SpeedEvent(this.kind, this.message, {this.done, this.total, this.candidate});

  final String kind;
  final String message;
  final int? done;
  final int? total;
  final SpeedCandidate? candidate;
}

/// 测速编排：三路候选 → 去重 → Isolate 并发探测 → 综合延迟排序 → SpeedRun。
class SpeedEngine {
  SpeedEngine({required Dio dio, required AppConfig config, AssetBundleSource? bundle})
      : _dio = dio,
        _config = config,
        _bundle = bundle;

  final Dio _dio;
  final AppConfig _config;
  final AssetBundleSource? _bundle;

  static const int maxCandidates = 48;

  final StreamController<SpeedEvent> _events = StreamController<SpeedEvent>.broadcast();
  Stream<SpeedEvent> get events => _events.stream;

  void _emit(SpeedEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  Future<List<IpSeed>> collectCandidates() async {
    final tasks = <Future<List<IpSeed>>>[];
    if (_config.accel.chinazEnabled) {
      _emit(const SpeedEvent('source', '正在拉取站长工具监测点…'));
      // 站长工具经常 10s 以上才给结果，最多等 8s，拿不到就用内置表先测
      tasks.add(
        ChinazSource(_dio).fetch().timeout(
          const Duration(seconds: 8),
          onTimeout: () => const <IpSeed>[],
        ).then((v) {
          if (v.isNotEmpty) _emit(SpeedEvent('source', '站长工具返回 ${v.length} 个候选', done: v.length));
          return v;
        }),
      );
    }
    final builtin = await BuiltinSource.fromAsset(bundle: _bundle?.bundle);
    tasks.add(builtin.fetch().then((v) {
      _emit(SpeedEvent('source', '内置 IP 表 ${v.length} 个候选', done: v.length));
      return v;
    }));
    if (_config.accel.userHostsUrl.trim().isNotEmpty) {
      tasks.add(UserHostsSource(_dio, _config.accel.userHostsUrl).fetch().then((v) {
        _emit(SpeedEvent('source', '自定义订阅 ${v.length} 个候选', done: v.length));
        return v;
      }));
    }

    final merged = <String, IpSeed>{};
    for (final list in await Future.wait(tasks)) {
      for (final seed in list) {
        merged[seed.ip] = merged.containsKey(seed.ip) ? merged[seed.ip]!.merge(seed) : seed;
      }
    }
    final all = merged.values.toList()
      ..sort((a, b) => (a.chinazMs ?? 99999).compareTo(b.chinazMs ?? 99999));
    return all.take(maxCandidates).toList();
  }

  Future<SpeedRun> run({bool withIcmp = true}) async {
    final seeds = await collectCandidates();
    if (seeds.isEmpty) {
      _emit(const SpeedEvent('error', '没有可用候选：请检查网络或自定义 hosts'));
      return SpeedRun(at: DateTime.now(), candidates: const [], sourceNote: '无候选');
    }

    _emit(SpeedEvent('probe', '开始探测 ${seeds.length} 个候选（并发 ${_config.accel.concurrency}）', done: 0, total: seeds.length));

    final byIp = {for (final s in seeds) s.ip: s};
    final raw = await probeBatch(
      seeds.map((s) => s.ip).toList(),
      timeoutMs: _config.accel.timeoutMs,
      concurrency: _config.accel.concurrency,
    );

    final candidates = <SpeedCandidate>[];
    for (final r in raw) {
      final seed = byIp[r.ip];
      final eliminated = Scoring.eliminated(loss: r.loss, tlsOk: r.ok, tcpOk: r.ok);
      final composite = eliminated
          ? 0.0
          : Scoring.compositeMs(
              tcpMs: r.tcpMs.toDouble(),
              tlsMs: r.tlsMs.toDouble(),
              ttfbMs: r.ttfbMs.toDouble(),
              loss: r.loss,
            );
      final c = SpeedCandidate(
        ip: r.ip,
        monitors: seed?.monitors ?? const [],
        tcpMs: r.tcpMs,
        tlsMs: r.tlsMs,
        ttfbMs: r.ttfbMs,
        loss: r.loss,
        compositeMs: composite,
        score: eliminated ? 0 : Scoring.score(composite),
        chinazMs: seed?.chinazMs,
        tlsOk: r.ok,
        ok: !eliminated && r.ok,
        error: r.error,
      );
      candidates.add(c);
      if (c.ok) _emit(SpeedEvent('probe', '${c.monitorLabel} → ${c.compositeMs.round()}ms', candidate: c));
    }

    final merged = Scoring.mergeByIp(candidates);
    final ranked = merged.where((c) => c.ok).toList()
      ..sort((a, b) => a.compositeMs.compareTo(b.compositeMs));

    // ICMP 只对前 5 名补测：既满足"展示"，又不额外拖慢整体流程。
    if (withIcmp) {
      for (var i = 0; i < ranked.length && i < 5; i++) {
        final ms = await icmpPing(ranked[i].ip);
        if (ms != null) ranked[i] = ranked[i].copyWith(icmpMs: ms);
      }
    }

    _emit(SpeedEvent('done', '测速完成，${ranked.length} 个可用节点', done: ranked.length, total: ranked.length));
    Log.i('speed', '测速完成：${ranked.length}/${candidates.length} 可用');

    return SpeedRun(
      at: DateTime.now(),
      candidates: ranked,
      sourceNote: '候选 ${seeds.length} · 可用 ${ranked.length}',
    );
  }

  Future<void> dispose() async {
    await _events.close();
  }
}

/// 让引擎不直接依赖 Flutter 的 rootBundle，测试与其他宿主可注入。
class AssetBundleSource {
  const AssetBundleSource(this.bundle);

  final AssetBundle bundle;
}
