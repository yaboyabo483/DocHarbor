import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/repo_ref.dart';
import '../../domain/models/tree_snapshot.dart';
import '../config/config_store.dart';
import '../net/urls.dart';
import 'logging.dart';
import 'portable_paths.dart';

class DownloadException implements Exception {
  DownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Android 9 及以下写公共 Downloads 需要存储权限；UI 收到这个异常后弹确认再申请。
class DownloadPermissionRequired implements Exception {
  const DownloadPermissionRequired();
}

class DownloadBatchResult {
  const DownloadBatchResult({required this.saved, required this.failed, required this.errors});

  final int saved;
  final int failed;
  final List<String> errors;
}

typedef _DownloadCandidate = ({Dio client, String url, Map<String, String> headers, String label});

/// 文件下载：先写缓存临时文件，再按平台保存到用户在设置里指定的目录。
/// 下载链路复用测速后的 IP 覆盖：raw → jsDelivr → API raw。
class DownloadService {
  DownloadService({
    required this.plain,
    required this.api,
    required this.config,
    required this.paths,
  });

  final Dio plain;
  final Dio api;
  final ConfigStore config;
  final AppPaths paths;

  static const MethodChannel _channel = MethodChannel('docharbor/downloads');

  String get configuredDir => config.value.browse.downloadDir.trim();

  String get defaultDirLabel => Platform.isAndroid ? 'Download/DocHarbor' : '系统下载目录/DocHarbor';

  String get displayDir => configuredDir.isEmpty ? defaultDirLabel : configuredDir;

  Future<bool> androidNeedsPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      final has = await _channel.invokeMethod<bool>('hasWritePermission');
      return has == false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestAndroidPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('requestWritePermission') ?? false;
    } catch (e) {
      Log.w('download', '申请存储权限失败：$e');
      return false;
    }
  }

  Future<String> download({
    required RepoRef repo,
    required String ref,
    required TreeEntry entry,
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    if (Platform.isAndroid && await androidNeedsPermission()) {
      throw const DownloadPermissionRequired();
    }

    final tempDir = Directory(p.join(paths.cacheDir.path, 'downloads'));
    await tempDir.create(recursive: true);
    final safe = _safeName(entry.name);
    final temp = File(p.join(tempDir.path, '${DateTime.now().microsecondsSinceEpoch}_$safe'));

    final rawUrl = Urls.raw(repo, ref, entry.path);
    final large = entry.size > 3 * 1024 * 1024;
    final candidates = <_DownloadCandidate>[];
    final seen = <String>{};
    void add(Dio client, String url, Map<String, String> headers, String label) {
      if (!seen.add(url)) return;
      candidates.add((client: client, url: url, headers: headers, label: label));
    }

    // >3MB 的文件直连 raw 经常几十 KB/s，优先走镜像站。
    if (large) {
      for (final prefix in _mirrorPrefixes()) {
        add(plain, '$prefix$rawUrl', const {}, 'mirror');
      }
    } else {
      // 小文件也先走公共镜像：raw 被 DNS/网络挡住、jsDelivr 不通、
      // 匿名 API 限流时，只靠那三条链路会全部失败，大文件反而能下。
      for (final prefix in _mirrorPrefixes(publicFirst: true)) {
        add(plain, '$prefix$rawUrl', const {}, 'mirror');
      }
    }
    add(plain, rawUrl, const {}, 'raw');
    add(plain, Urls.jsDelivr(repo, ref, entry.path), const {}, 'jsdelivr');
    add(api, Urls.apiRaw(repo, ref, entry.path), const {'Accept': 'application/vnd.github.raw'}, 'api');

    final ranked = large ? await _rankCandidates(candidates, onStatus: onStatus) : candidates;
    Object? lastError;
    for (final c in ranked) {
      try {
        onStatus?.call('正在下载（${c.label}）…');
        if (large && entry.size >= 8 * 1024 * 1024) {
          try {
            await _downloadParallel(c, temp, entry.size, onProgress);
          } catch (e) {
            // 有些镜像/服务器不支持 Range，退回单连接。
            Log.w('download', '分片下载失败，改单连接（${c.label}）：$e');
            await _downloadOnce(c, temp, onProgress);
          }
        } else {
          await _downloadOnce(
            c,
            temp,
            onProgress,
            receiveTimeout: large ? const Duration(minutes: 3) : const Duration(seconds: 45),
          );
        }
        final length = await temp.exists() ? await temp.length() : 0;
        // 仓库里很多小 markdown/口诀只有几百字节，不能按更新包的 1KB 下限拦。
        if (length == 0) throw DownloadException('下载内容为空');
        if (entry.size > 0 && length != entry.size) {
          throw DownloadException('文件大小不匹配（$length/${entry.size}）');
        }
        final saved = await _saveToDestination(temp, safe);
        try {
          await temp.delete();
        } catch (_) {}
        Log.i('download', '已保存 ${entry.path}（${c.label}）→ $saved');
        return saved;
      } catch (e) {
        lastError = e;
        if (e is DownloadPermissionRequired) rethrow;
        Log.w('download', '下载失败（${c.label} ${c.url}）：$e');
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
    }
    throw DownloadException('下载失败：$lastError');
  }

  /// ghproxy 类镜像前缀；小文件优先用公共镜像，避免设置里一个失效的
  /// ghproxy 模板把每个小文件都卡十几秒。大文件会先测速，顺序不影响。
  List<String> _mirrorPrefixes({bool publicFirst = false}) {
    final out = <String>[];
    void add(String prefix) {
      var p = prefix.trim();
      if (p.isEmpty) return;
      if (!p.endsWith('/')) p = '$p/';
      if (!out.contains(p)) out.add(p);
    }

    final configured = <String>[];
    for (final m in config.value.accel.mirrors.where((m) => m.enabled && m.tpl.isNotEmpty)) {
      final idx = m.tpl.indexOf('https://github.com');
      if (idx > 0) configured.add(m.tpl.substring(0, idx));
    }
    const defaults = [
      'https://ghfast.top/',
      'https://gh-proxy.com/',
      'https://ghproxy.net/',
      'https://ghproxy.cc/',
      'https://hub.gitmirror.com/',
      'https://github.moeyy.xyz/',
    ];
    if (publicFirst) {
      for (final p in defaults) {
        add(p);
      }
      for (final p in configured) {
        add(p);
      }
    } else {
      for (final p in configured) {
        add(p);
      }
      for (final p in defaults) {
        add(p);
      }
    }
    return out;
  }

  /// 下载到应用内部文件（离线仓库压缩包），不走公共下载目录、不申请存储权限。
  Future<int> downloadToFile({
    required String url,
    required File destination,
    String apiUrl = '',
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    final candidates = <_DownloadCandidate>[];
    final seen = <String>{};
    void add(Dio client, String target, Map<String, String> headers, String label) {
      if (target.isEmpty || !seen.add(target)) return;
      candidates.add((client: client, url: target, headers: headers, label: label));
    }

    if (url.startsWith('https://github.com/')) {
      for (final prefix in _mirrorPrefixes(publicFirst: true)) {
        add(plain, '$prefix$url', const {}, 'mirror');
      }
    }
    add(plain, url, const {}, 'direct');
    if (apiUrl.isNotEmpty) {
      add(api, apiUrl, const {'Accept': 'application/octet-stream'}, 'api');
    }

    final ranked = await _rankCandidates(candidates, onStatus: onStatus);
    Object? lastError;
    for (final c in ranked) {
      try {
        onStatus?.call('正在下载（${c.label}）…');
        await _downloadOnce(c, destination, onProgress, receiveTimeout: const Duration(minutes: 10));
        final length = await destination.exists() ? await destination.length() : 0;
        if (length < 22) throw DownloadException('下载内容异常');
        return length;
      } catch (e) {
        lastError = e;
        Log.w('archive', '压缩包下载失败（${c.label}）：$e');
        try {
          if (await destination.exists()) await destination.delete();
        } catch (_) {}
      }
    }
    throw DownloadException('压缩包下载失败：$lastError');
  }

  /// 直接下载一个公网 URL（GitHub Release 资产），仍然走同一套保存/权限逻辑。
  ///
  /// 更新包优先走加速镜像（设置里启用的 ghproxy 类模板会自动提取前缀），
  /// 再回退直连与 API；镜像/直连返回错误页时用文件大小校验拦掉。
  Future<String> downloadFromUrl({
    required String url,
    required String fileName,
    String apiUrl = '',
    int expectedBytes = 0,
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    if (Platform.isAndroid && await androidNeedsPermission()) {
      throw const DownloadPermissionRequired();
    }
    final tempDir = Directory(p.join(paths.cacheDir.path, 'downloads'));
    await tempDir.create(recursive: true);
    final safe = _safeName(fileName);
    final temp = File(p.join(tempDir.path, '${DateTime.now().microsecondsSinceEpoch}_$safe'));

    final candidates = <({Dio client, String url, Map<String, String> headers, String label})>[];
    final seen = <String>{};
    void add(Dio client, String target, Map<String, String> headers, String label) {
      if (target.isEmpty || !seen.add(target)) return;
      candidates.add((client: client, url: target, headers: headers, label: label));
    }

    final canMirror = url.startsWith('https://github.com/');
    if (canMirror) {
      for (final prefix in _mirrorPrefixes()) {
        add(plain, '$prefix$url', const {}, 'mirror');
      }
    }
    add(plain, url, const {}, 'direct');
    add(api, url, const {'Accept': 'application/vnd.github.raw'}, 'api');
    if (apiUrl.isNotEmpty) {
      add(api, apiUrl, const {'Accept': 'application/octet-stream'}, 'api-asset');
    }

    // 先并发测一下每条链路前 64KB 的速度，避免死守一个很慢的镜像。
    final ranked = await _rankCandidates(candidates, onStatus: onStatus);

    Object? lastError;
    for (final c in ranked) {
      try {
        onStatus?.call('正在下载（${c.label}）…');
        if (expectedBytes >= 8 * 1024 * 1024) {
          try {
            await _downloadParallel(c, temp, expectedBytes, onProgress);
          } catch (e) {
            Log.w('update', '分片下载失败，改单连接（${c.label}）：$e');
            await _downloadOnce(c, temp, onProgress);
          }
        } else {
          await _downloadOnce(c, temp, onProgress);
        }
        final length = await temp.exists() ? await temp.length() : 0;
        if (length < 1024) throw DownloadException('下载内容异常');
        if (expectedBytes > 0 && length != expectedBytes) {
          throw DownloadException('文件大小不匹配（$length/$expectedBytes）');
        }
        final saved = await _saveToDestination(temp, safe);
        try {
          await temp.delete();
        } catch (_) {}
        Log.i('update', '更新包已保存（${c.label}）→ $saved');
        return saved;
      } catch (e) {
        lastError = e;
        if (e is DownloadPermissionRequired) rethrow;
        Log.w('update', '更新包下载失败（${c.label}）：$e');
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
    }
    throw DownloadException('下载失败：$lastError');
  }

  /// 并发探测前 64KB，按速度降序；没有任何链路出数据时保留原顺序。
  Future<List<_DownloadCandidate>> _rankCandidates(
    List<_DownloadCandidate> candidates, {
    void Function(String status)? onStatus,
  }) async {
    if (candidates.length < 2) return candidates;
    onStatus?.call('正在探测加速镜像…');
    final scored = await Future.wait(candidates.map((c) async => (c, await _probe(c))));
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final withData = scored.where((e) => e.$2 > 0).map((e) => e.$1).toList();
    if (withData.isEmpty) {
      onStatus?.call('镜像未响应，尝试直连…');
      return candidates;
    }
    onStatus?.call('已选择 ${withData.first.label} 链路');
    final noData = scored.where((e) => e.$2 <= 0).map((e) => e.$1).toList();
    return [...withData, ...noData];
  }

  Future<double> _probe(_DownloadCandidate c) async {
    final token = CancelToken();
    var bytes = 0;
    final sw = Stopwatch()..start();
    try {
      final resp = await c.client.get<ResponseBody>(
        c.url,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          connectTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 3),
          sendTimeout: const Duration(seconds: 3),
          headers: {...c.headers, 'Range': 'bytes=0-131071', 'Accept': 'application/octet-stream'},
          validateStatus: (code) => code == 200 || code == 206,
          followRedirects: true,
        ),
      );
      await for (final chunk in resp.data!.stream) {
        bytes += chunk.length;
        if (bytes >= 64 * 1024 || sw.elapsedMilliseconds > 2500) {
          token.cancel('probe done');
          break;
        }
      }
    } catch (_) {
      // 探测失败按 0 分处理
    }
    final seconds = (sw.elapsedMilliseconds / 1000).clamp(0.2, 30.0);
    return bytes / seconds;
  }

  /// 单条链路完整下载；前 12 秒若拿不到 64KB 就判定为慢链路，换下一条。
  Future<void> _downloadOnce(
    _DownloadCandidate c,
    File temp,
    void Function(int received, int total)? onProgress, {
    Duration receiveTimeout = const Duration(minutes: 3),
  }) async {
    final cancel = CancelToken();
    var received = 0;
    final sw = Stopwatch()..start();
    final watchdog = Timer.periodic(const Duration(seconds: 2), (_) {
      if (sw.elapsed > const Duration(seconds: 12) && received < 64 * 1024) {
        cancel.cancel('slow');
        return;
      }
      final seconds = sw.elapsedMilliseconds / 1000;
      if (seconds > 25 && received / seconds < 25 * 1024) {
        cancel.cancel('slow');
      }
    });
    try {
      await c.client.download(
        c.url,
        temp.path,
        deleteOnError: true,
        cancelToken: cancel,
        options: Options(
          receiveTimeout: receiveTimeout,
          connectTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 15),
          headers: {...c.headers, 'Accept': 'application/octet-stream'},
          followRedirects: true,
        ),
        onReceiveProgress: (r, total) {
          received = r;
          onProgress?.call(r, total);
        },
      );
    } finally {
      watchdog.cancel();
    }
  }

  /// 大文件多连接分片：单个连接被镜像限速时，8~12 路并行通常能显著提速。
  /// 服务器不支持 Range（返回 200）时抛错，外层退回单连接。
  Future<void> _downloadParallel(
    _DownloadCandidate c,
    File temp,
    int total,
    void Function(int received, int total)? onProgress,
  ) async {
    if (total <= 0) throw DownloadException('文件大小未知，无法分片');
    final chunkCount = (total / (8 * 1024 * 1024)).ceil().clamp(2, 12);
    final chunkSize = (total / chunkCount).ceil();
    final parts = List<File?>.filled(chunkCount, null);
    final cancel = CancelToken();
    var received = 0;
    var lastReport = 0;
    final sw = Stopwatch()..start();
    final watchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      final seconds = sw.elapsedMilliseconds / 1000;
      if (seconds > 20 && received / seconds < 30 * 1024) {
        cancel.cancel('slow');
      }
    });

    try {
      await Future.wait(List.generate(chunkCount, (i) async {
        final start = i * chunkSize;
        if (start >= total) return;
        final end = min(start + chunkSize - 1, total - 1);
        final part = File('${temp.path}.part$i');
        parts[i] = part;
        final resp = await c.client.get<ResponseBody>(
          c.url,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.stream,
            receiveTimeout: const Duration(minutes: 5),
            sendTimeout: const Duration(seconds: 20),
            headers: {...c.headers, 'Accept': 'application/octet-stream', 'Range': 'bytes=$start-$end'},
            validateStatus: (code) => code == 206,
            followRedirects: true,
          ),
        );
        final sink = part.openWrite();
        try {
          await for (final chunk in resp.data!.stream) {
            sink.add(chunk);
            received += chunk.length;
            final now = sw.elapsedMilliseconds;
            if (now - lastReport > 200) {
              lastReport = now;
              onProgress?.call(received, total);
            }
          }
        } finally {
          await sink.close();
        }
        if (await part.length() != end - start + 1) {
          throw DownloadException('分片大小不匹配');
        }
      }, ));
    } catch (e) {
      cancel.cancel('abort');
      for (final part in parts) {
        try {
          await part?.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      watchdog.cancel();
    }

    final sink = temp.openWrite();
    try {
      for (final part in parts) {
        if (part != null) await sink.addStream(part.openRead());
      }
    } finally {
      await sink.close();
    }
    for (final part in parts) {
      try {
        await part?.delete();
      } catch (_) {}
    }
    if (await temp.length() != total) throw DownloadException('分片合并后大小不匹配');
    onProgress?.call(total, total);
  }

  Future<DownloadBatchResult> downloadMany({
    required RepoRef repo,
    required String ref,
    required List<TreeEntry> entries,
    void Function(int done, int total, String name)? onProgress,
    void Function(int received, int total)? onBytes,
    void Function(String status)? onStatus,
  }) async {
    var saved = 0;
    var failed = 0;
    final errors = <String>[];
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      onProgress?.call(i, entries.length, e.name);
      try {
        await download(repo: repo, ref: ref, entry: e, onProgress: onBytes, onStatus: onStatus);
        saved++;
      } on DownloadPermissionRequired {
        rethrow;
      } catch (err) {
        failed++;
        errors.add('${e.name}: $err');
      }
    }
    onProgress?.call(entries.length, entries.length, '');
    return DownloadBatchResult(saved: saved, failed: failed, errors: errors);
  }

  Future<String> _saveToDestination(File temp, String name) async {
    if (Platform.isAndroid) {
      final relative = _androidRelativeDir(configuredDir);
      try {
        final saved = await _channel.invokeMethod<String>('saveFile', {
          'tempPath': temp.path,
          'fileName': name,
          'relativeDir': relative,
          'mimeType': _mimeOf(name),
        });
        if (saved == null || saved.isEmpty) throw DownloadException('系统未返回保存位置');
        return saved;
      } on PlatformException catch (e) {
        if (e.code == 'permission_required') throw const DownloadPermissionRequired();
        throw DownloadException(e.message ?? '保存失败');
      } on MissingPluginException {
        throw DownloadException('当前安装包缺少 Android 保存插件');
      }
    }

    Directory dir;
    final configured = configuredDir;
    if (configured.isNotEmpty) {
      dir = Directory(configured);
    } else {
      Directory? downloads;
      try {
        downloads = await getDownloadsDirectory();
      } catch (_) {}
      dir = Directory(p.join(downloads?.path ?? p.join(paths.root.path, 'downloads'), 'DocHarbor'));
    }
    await dir.create(recursive: true);
    final target = _uniqueTarget(dir, name);
    await temp.copy(target.path);
    return target.path;
  }

  static String _androidRelativeDir(String configured) {
    var s = configured.replaceAll('\\', '/').trim();
    if (s.isEmpty) return 'Download/DocHarbor';
    const prefix = '/storage/emulated/0/';
    if (s.startsWith(prefix)) s = s.substring(prefix.length);
    if (s.startsWith('/sdcard/')) s = s.substring('/sdcard/'.length);
    if (s.startsWith('/mnt/sdcard/')) s = s.substring('/mnt/sdcard/'.length);
    s = s.replaceFirst(RegExp(r'^/+'), '');
    final lower = s.toLowerCase();
    if (lower == 'download') return 'Download/DocHarbor';
    if (lower.startsWith('download/')) return s;
    return 'Download/$s';
  }

  static final RegExp _badChars = RegExp(r'[\\/:*?"<>|\x00-\x1f]');

  static String _safeName(String name) {
    final cleaned = name.replaceAll(_badChars, '_').trim();
    return cleaned.isEmpty ? 'download' : cleaned;
  }

  static File _uniqueTarget(Directory dir, String name) {
    var target = File(p.join(dir.path, name));
    if (!target.existsSync()) return target;
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    for (var i = 1; i < 1000; i++) {
      target = File(p.join(dir.path, '$base ($i)$ext'));
      if (!target.existsSync()) return target;
    }
    return File(p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_$name'));
  }

  static String _mimeOf(String name) {
    final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
    return switch (ext) {
      'apk' => 'application/vnd.android.package-archive',
      'pdf' => 'application/pdf',
      'zip' => 'application/zip',
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'svg' => 'image/svg+xml',
      'mp3' => 'audio/mpeg',
      'mp4' => 'video/mp4',
      'txt' || 'md' || 'log' => 'text/plain',
      'json' => 'application/json',
      'doc' => 'application/msword',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'ppt' => 'application/vnd.ms-powerpoint',
      'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      _ => 'application/octet-stream',
    };
  }
}
