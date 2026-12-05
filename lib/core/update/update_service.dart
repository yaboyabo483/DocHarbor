import 'dart:io';

import 'package:dio/dio.dart';

import '../app_version.dart';
import '../io/logging.dart';
import '../store/db.dart';
import '../store/meta_store.dart';

class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.url, this.apiUrl = '', this.size = 0});

  final String name;
  final String url;

  /// GitHub API asset 地址（带 token 时走 api.github.com，可命中加速节点）。
  final String apiUrl;
  final int size;

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'apiUrl': apiUrl, 'size': size};
}

class AppRelease {
  const AppRelease({
    required this.tag,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.assets,
    this.publishedAt,
  });

  final String tag;
  final String name;
  final String body;
  final String htmlUrl;
  final List<ReleaseAsset> assets;
  final DateTime? publishedAt;

  String get version {
    var v = tag.trim();
    if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
    return v;
  }

  bool get isNewer => AppVersion.compare(version, AppVersion.current) > 0;

  /// 当前平台最合适的安装包：Android 优先 apk，Windows 优先 portable zip。
  ReleaseAsset? get platformAsset {
    if (assets.isEmpty) return null;
    bool ends(String name, String ext) => name.toLowerCase().endsWith(ext);
    if (Platform.isAndroid) {
      for (final a in assets) {
        if (ends(a.name, '.apk')) return a;
      }
      return null;
    }
    if (Platform.isWindows) {
      final zips = assets.where((a) => ends(a.name, '.zip')).toList();
      for (final a in zips) {
        final n = a.name.toLowerCase();
        if (n.contains('windows') || n.contains('portable')) return a;
      }
      if (zips.isNotEmpty) return zips.first;
      return null;
    }
    return assets.first;
  }

  factory AppRelease.fromJson(Map<String, dynamic> j) {
    final rawAssets = j['assets'];
    final assets = <ReleaseAsset>[];
    if (rawAssets is List) {
      for (final item in rawAssets.whereType<Map>()) {
        final m = item.cast<String, dynamic>();
        final name = (m['name'] as String?)?.trim() ?? '';
        final url = (m['browser_download_url'] as String?)?.trim() ?? '';
        if (name.isEmpty || url.isEmpty) continue;
        assets.add(
          ReleaseAsset(
            name: name,
            url: url,
            apiUrl: (m['url'] as String?)?.trim() ?? '',
            size: (m['size'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }
    return AppRelease(
      tag: (j['tag_name'] as String?)?.trim() ?? '',
      name: (j['name'] as String?)?.trim() ?? '',
      body: (j['body'] as String?) ?? '',
      htmlUrl: (j['html_url'] as String?)?.trim() ?? '',
      assets: assets,
      publishedAt: DateTime.tryParse(j['published_at'] as String? ?? ''),
    );
  }
}

/// 启动后闲时检查 GitHub Releases；只查 DocHarbor 自己的发布仓库。
class UpdateService {
  UpdateService({
    required this.dio,
    required this.store,
    this.owner = 'yaboyabo483',
    this.repo = 'DocHarbor',
    this.checkInterval = const Duration(hours: 3),
  });

  final Dio dio;
  final Store store;
  final String owner;
  final String repo;
  final Duration checkInterval;

  bool lastFailed = false;

  Future<AppRelease?> latest() async {
    lastFailed = false;
    try {
      final resp = await dio.get<Map<String, dynamic>>(
        '/repos/$owner/$repo/releases/latest',
        options: Options(validateStatus: (code) => code == 200 || code == 404),
      );
      if (resp.statusCode == 404) return null;
      final data = resp.data;
      if (data == null) return null;
      final release = AppRelease.fromJson(data);
      if (release.tag.isEmpty) return null;
      return release;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      lastFailed = true;
      Log.w('update', '检查更新失败：$e');
      return null;
    } catch (e) {
      lastFailed = true;
      Log.w('update', '检查更新失败：$e');
      return null;
    }
  }

  Future<bool> shouldCheck() async {
    try {
      final raw = await store.meta('update_checked_at');
      final at = int.tryParse(raw ?? '');
      if (at == null) return true;
      final last = DateTime.fromMillisecondsSinceEpoch(at);
      return DateTime.now().difference(last) > checkInterval;
    } catch (_) {
      return true;
    }
  }

  Future<void> markChecked() async {
    try {
      await store.setMeta('update_checked_at', '${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
  }
}
