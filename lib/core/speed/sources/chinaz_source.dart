import 'dart:async';

import 'package:dio/dio.dart';

import '../../io/logging.dart';
import '../ip_source.dart';

/// 源 A：站长工具测速页。页面异步渲染、经常返回"正在加载..."，
/// 所以固定 3 次指数退避（1.5s / 3s / 6s），拿不到就静默降级。
class ChinazSource implements IpSource {
  ChinazSource(this._dio);

  final Dio _dio;

  static const String url = 'https://mping.chinaz.com/speedworld/github.com';
  static const List<int> backoffMs = [1500, 3000, 6000];

  @override
  String get name => '站长工具';

  @override
  Future<List<IpSeed>> fetch() async {
    for (var attempt = 0; attempt < backoffMs.length; attempt++) {
      try {
        final resp = await _dio.get<String>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            receiveTimeout: const Duration(seconds: 12),
            sendTimeout: const Duration(seconds: 8),
            headers: {
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) DocHarbor/1.0',
              'Accept': 'text/html,application/xhtml+xml',
              'Accept-Language': 'zh-CN,zh;q=0.9',
            },
          ),
        );
        final seeds = parse(resp.data ?? '');
        if (seeds.isNotEmpty) {
          Log.i('speed', 'chinaz 命中 ${seeds.length} 个候选（第 ${attempt + 1} 次）');
          return seeds;
        }
        Log.w('speed', 'chinaz 第 ${attempt + 1} 次页面未渲染出 IP，退避重试');
      } catch (e) {
        Log.w('speed', 'chinaz 第 ${attempt + 1} 次请求失败：$e');
      }
      if (attempt < backoffMs.length - 1) {
        await Future<void>.delayed(Duration(milliseconds: backoffMs[attempt]));
      }
    }
    return const [];
  }

  /// 只做"候选池"，不做评分：chinaz 的数字不可信，真实延迟一律自己测。
  static List<IpSeed> parse(String html) {
    if (html.isEmpty) return const [];
    final seeds = <String, IpSeed>{};
    for (final m in RegExp(r'<tr[\s\S]*?</tr>', caseSensitive: false).allMatches(html)) {
      final row = m.group(0)!;
      final ipMatch = RegExp(r'\b(\d{1,3}(?:\.\d{1,3}){3})\b').firstMatch(row);
      if (ipMatch == null) continue;
      final ip = ipMatch.group(1)!;
      if (!isPublicIpv4(ip)) continue;

      final text = _strip(row);
      final msMatch = RegExp(r'(\d{1,5})\s*ms', caseSensitive: false).firstMatch(text);
      final chinazMs = msMatch == null ? null : int.tryParse(msMatch.group(1)!);

      var label = text.replaceAll(ip, ' ').replaceAll(RegExp(r'\d{1,5}\s*ms', caseSensitive: false), ' ');
      label = label.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (label.length > 24) label = label.substring(0, 24);
      if (label.isEmpty) label = '未命名监测点';

      final seed = IpSeed(ip: ip, monitors: [label], chinazMs: chinazMs);
      seeds[ip] = seeds.containsKey(ip) ? seeds[ip]!.merge(seed) : seed;
    }
    return seeds.values.toList();
  }

  static String _strip(String html) => html
      .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
