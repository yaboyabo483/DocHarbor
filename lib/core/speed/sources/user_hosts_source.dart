import 'package:dio/dio.dart';

import '../../io/logging.dart';
import '../ip_source.dart';

/// 源 C：用户自定义 hosts 订阅（默认关）。格式兼容 "1.2.3.4 github.com" 与 hosts 注释。
class UserHostsSource implements IpSource {
  UserHostsSource(this._dio, this._url, {this.hosts = const ['github.com', 'api.github.com', 'raw.githubusercontent.com']});

  final Dio _dio;
  final String _url;
  final List<String> hosts;

  @override
  String get name => '自定义订阅';

  @override
  Future<List<IpSeed>> fetch() async {
    if (_url.trim().isEmpty) return const [];
    try {
      final resp = await _dio.get<String>(
        _url.trim(),
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 8),
          headers: {'User-Agent': 'DocHarbor/1.0'},
        ),
      );
      return parse(resp.data ?? '', hosts);
    } catch (e) {
      Log.w('speed', '自定义 hosts 订阅失败：$e');
      return const [];
    }
  }

  static List<IpSeed> parse(String text, List<String> wanted) {
    final seeds = <String, IpSeed>{};
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final clean = line.split('#').first.trim();
      if (clean.isEmpty) continue;
      final parts = clean.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final ip = parts.first;
      if (!isPublicIpv4(ip)) continue;
      final names = parts.skip(1).where((h) => wanted.any((w) => h == w || h.endsWith('.$w')));
      if (names.isEmpty) continue;
      final seed = IpSeed(ip: ip, monitors: ['订阅']);
      seeds[ip] = seeds.containsKey(ip) ? seeds[ip]!.merge(seed) : seed;
    }
    return seeds.values.toList();
  }
}
