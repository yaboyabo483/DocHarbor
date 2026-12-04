import 'dart:convert';

import 'package:flutter/services.dart';

import '../../io/logging.dart';
import '../ip_source.dart';

/// 源 B：内置官方 IP 段常量表（离线兜底）。表是数据不是结构，允许随版本更新。
class BuiltinSource implements IpSource {
  BuiltinSource(this._json);

  final String _json;

  @override
  String get name => '内置 IP 表';

  static Future<BuiltinSource> fromAsset({AssetBundle? bundle}) async {
    final b = bundle ?? rootBundle;
    try {
      return BuiltinSource(await b.loadString('assets/builtin_hosts.json'));
    } catch (e) {
      Log.w('speed', '内置 IP 表读取失败：$e');
      return BuiltinSource('{}');
    }
  }

  @override
  Future<List<IpSeed>> fetch() async {
    final map = _decode(_json);
    final seeds = <String, IpSeed>{};
    for (final entry in map.entries) {
      for (final ip in entry.value) {
        if (!isPublicIpv4(ip)) continue;
        final seed = IpSeed(ip: ip, monitors: [entry.key]);
        seeds[ip] = seeds.containsKey(ip) ? seeds[ip]!.merge(seed) : seed;
      }
    }
    return seeds.values.toList();
  }

  Map<String, List<String>> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final hosts = decoded['hosts'];
      final src = hosts is Map ? hosts : decoded;
      final out = <String, List<String>>{};
      src.forEach((k, v) {
        if (v is List) {
          out['$k'] = v.whereType<String>().toList();
        }
      });
      return out;
    } catch (e) {
      Log.w('speed', '内置 IP 表格式错误：$e');
      return const {};
    }
  }
}
