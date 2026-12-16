import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import 'logging.dart';

/// 一条备用取图地址。raw 域被墙/被 DNS 黑洞时按顺序兜底。
class MediaFallback {
  const MediaFallback({required this.build, required this.label, this.needsAuth = false});

  /// raw URL → 备用 URL；返回空串表示这条不适用。
  final String Function(String rawUrl) build;
  final String label;

  /// true 表示该地址需要带 token（走 githubDio）。
  final bool needsAuth;
}

/// 图片/附件磁盘缓存 + 内存 LRU。
///
/// 取图链路：raw.githubusercontent.com → jsDelivr CDN → API raw（带 token）。
/// 全部经 Dio，所以 §四 的域名覆盖对图片同样生效（Image.network 绕不过 Adapter，故不用）。
class MediaCache {
  MediaCache({
    required this.dio,
    required this.apiDio,
    required this.dir,
    this.memoryMaxBytes = 32 * 1024 * 1024,
  });

  final Dio dio;

  /// 带鉴权的 GitHub API 客户端（token 由拦截器注入）。
  final Dio apiDio;
  final Directory dir;
  final int memoryMaxBytes;

  /// 备用源，按顺序尝试。
  List<MediaFallback> fallbacks = const [];

  /// raw 域整体判死后的冷却；冷却期内直接走备用源，不再一篇篇撞 DNS。
  static const Duration _rawCooldown = Duration(minutes: 5);
  DateTime? _rawDownUntil;

  final Map<String, Uint8List> _memory = {};
  int _memoryBytes = 0;

  /// 自动离线关闭时不把网络图片落盘，只在本次会话内存里缓存。
  bool persistToDisk = true;

  bool get rawAvailable {
    final until = _rawDownUntil;
    return until == null || DateTime.now().isAfter(until);
  }

  /// 测试用：把 raw 链路标记为不可用，验证只靠 CDN/API 也能取到图。
  void debugMarkRawDown([Duration duration = const Duration(minutes: 5)]) {
    _rawDownUntil = DateTime.now().add(duration);
  }

  /// 便于测试与诊断：一次取图会依次尝试哪些地址。
  List<String> candidateUrls(String rawUrl) {
    final out = <String>[];
    if (rawAvailable) out.add(rawUrl);
    for (final f in fallbacks) {
      final u = f.build(rawUrl);
      if (u.isNotEmpty && !out.contains(u)) out.add(u);
    }
    return out;
  }

  Dio _clientFor(String url) => url.contains('api.github.com') ? apiDio : dio;

  File _fileFor(String url) {
    final hash = sha1.convert(utf8.encode(url)).toString();
    return File(p.join(dir.path, hash));
  }

  Future<Uint8List?> bytes(String url, {bool refresh = false}) async {
    final cached = _memory[url];
    if (cached != null && !refresh) return cached;

    // 离线仓库解压出的图片：直接读本地文件，不落附件缓存。
    if (url.startsWith('file://')) {
      try {
        final data = await File.fromUri(Uri.parse(url)).readAsBytes();
        _remember(url, data);
        return data;
      } catch (e) {
        Log.w('media', '读本地图片失败：$e');
        return null;
      }
    }

    final file = _fileFor(url);
    if (!refresh && await file.exists()) {
      try {
        final data = await file.readAsBytes();
        _remember(url, data);
        return data;
      } catch (e) {
        Log.w('media', '读缓存失败：$e');
      }
    }

    final candidates = candidateUrls(url);
    for (var i = 0; i < candidates.length; i++) {
      final target = candidates[i];
      final isRaw = i == 0 && target == url;
      try {
        final resp = await _clientFor(target).get<List<int>>(
          target,
          options: Options(
            responseType: ResponseType.bytes,
            receiveTimeout: const Duration(seconds: 30),
            sendTimeout: const Duration(seconds: 12),
            headers: {
              if (target.contains('api.github.com')) 'Accept': 'application/vnd.github.raw',
            },
          ),
        );
        final raw = resp.data;
        if (raw == null || raw.isEmpty) continue;
        final data = Uint8List.fromList(raw);
        _remember(url, data);
        if (persistToDisk) {
          try {
            await file.parent.create(recursive: true);
            await file.writeAsBytes(data, flush: false);
          } catch (e) {
            Log.w('media', '写缓存失败：$e');
          }
        }
        if (i > 0) Log.i('media', '取图成功（第 ${i + 1} 条链路：${_labelOf(i)}）');
        return data;
      } catch (e) {
        final msg = '$e';
        if (isRaw && !rawAvailable) break;
        if (isRaw && (msg.contains('Failed host lookup') || msg.contains('CERTIFICATE') || msg.contains('connection'))) {
          _rawDownUntil = DateTime.now().add(_rawCooldown);
          Log.w('media', 'raw 域不可用，5 分钟内直接走 CDN/API 兜底');
        }
        Log.w('media', '取图失败（${_labelOf(i)}）：$msg');
      }
    }
    Log.w('media', '所有取图链路都失败：$url');
    return null;
  }

  String _labelOf(int index) {
    if (index == 0) return 'raw';
    final i = index - 1;
    return i < fallbacks.length ? fallbacks[i].label : 'fallback';
  }

  void _remember(String url, Uint8List data) {
    final prev = _memory.remove(url);
    if (prev != null) _memoryBytes -= prev.length;
    _memory[url] = data;
    _memoryBytes += data.length;
    while (_memoryBytes > memoryMaxBytes && _memory.isNotEmpty) {
      final first = _memory.keys.first;
      final removed = _memory.remove(first)!;
      _memoryBytes -= removed.length;
    }
  }

  Future<void> clear() async {
    _memory.clear();
    _memoryBytes = 0;
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        await dir.create(recursive: true);
      }
    } catch (e) {
      Log.w('media', '清理附件缓存失败：$e');
    }
  }

  Future<int> diskBytes() async {
    try {
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final f in dir.list(followLinks: false)) {
        if (f is File) total += await f.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
