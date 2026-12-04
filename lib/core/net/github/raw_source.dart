import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../domain/models/repo_ref.dart';
import '../../config/config_model.dart';
import '../../io/logging.dart';

class RawDoc {
  const RawDoc({required this.text, required this.source, required this.sha});

  final String text;

  /// raw / api-raw / mirror:{label}
  final String source;
  final String sha;
}

/// 正文与二进制附件的实际下载器。所有请求都经过 IpOverrideAdapter，镜像只是换 URL。
class RawSource {
  RawSource({required this.plain, required this.api});

  final Dio plain;
  final Dio api;

  static const int maxDocBytes = 4 * 1024 * 1024;

  /// raw 域被证书/网络判死后的冷却时间：这段时间内直接走 API raw，省掉每篇文档一次注定失败的握手。
  DateTime? _rawDisabledAt;
  static const Duration _rawCooldown = Duration(minutes: 10);

  bool get _rawUsable {
    final at = _rawDisabledAt;
    return at == null || DateTime.now().difference(at) > _rawCooldown;
  }

  Future<RawDoc?> fetchDoc({
    required RepoRef repo,
    required String ref,
    required String path,
    List<MirrorConfig> mirrors = const [],
  }) async {
    final encodedPath = path.split('/').map(Uri.encodeComponent).join('/');

    // 1) raw 直连（最快，且支持大文件流式）
    if (_rawUsable) {
      try {
        final resp = await plain.get<List<int>>(
          'https://raw.githubusercontent.com/${repo.fullName}/$ref/$encodedPath',
          options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 25)),
        );
        final text = _decode(resp.data ?? const []);
        if (text != null) return RawDoc(text: text, source: 'raw', sha: '');
      } catch (e) {
        final msg = '$e';
        if (msg.contains('Hostname mismatch') ||
            msg.contains('CERTIFICATE_VERIFY_FAILED') ||
            msg.contains('Failed host lookup')) {
          _rawDisabledAt = DateTime.now();
          Log.w('raw', 'raw 域不可用（$msg），10 分钟内改用 API raw');
        } else {
          Log.w('raw', 'raw 直连失败 $path：$e');
        }
      }
    }

    // 2) jsDelivr 镜像：不占 API 配额，raw 被墙时最省事的一档
    try {
      final resp = await plain.get<List<int>>(
        'https://cdn.jsdelivr.net/gh/${repo.fullName}@$ref/$encodedPath',
        options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 25)),
      );
      final text = _decode(resp.data ?? const []);
      if (text != null) {
        Log.d('raw', 'jsDelivr 命中 $path');
        return RawDoc(text: text, source: 'jsdelivr', sha: '');
      }
    } catch (e) {
      Log.w('raw', 'jsDelivr 失败 $path：$e');
    }

    // 3) Contents API 的 raw 媒体类型（raw 域被劫持时仍能通）
    try {
      final resp = await api.get<List<int>>(
        '/repos/${repo.fullName}/contents/$encodedPath',
        queryParameters: {'ref': ref},
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Accept': 'application/vnd.github.raw'},
        ),
      );
      final text = _decode(resp.data ?? const []);
      if (text != null) return RawDoc(text: text, source: 'api-raw', sha: '');
    } catch (e) {
      Log.w('raw', 'api raw 失败 $path：$e');
    }

    // 4) 镜像模板（用户可增删测速）
    for (final m in mirrors.where((m) => m.enabled && m.tpl.isNotEmpty)) {
      final url = renderMirror(m.tpl, repo, ref, encodedPath);
      if (url == null) continue;
      try {
        final resp = await plain.get<List<int>>(
          url,
          options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 30)),
        );
        final text = _decode(resp.data ?? const []);
        if (text != null) return RawDoc(text: text, source: 'mirror:${m.label}', sha: '');
      } catch (e) {
        Log.w('raw', '镜像 ${m.label} 失败 $path：$e');
      }
    }
    return null;
  }

  Future<Uint8List?> fetchBytes(String url) async {
    try {
      final resp = await plain.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 30)),
      );
      final data = resp.data;
      return data == null ? null : Uint8List.fromList(data);
    } catch (e) {
      Log.w('raw', '附件下载失败 $url：$e');
      return null;
    }
  }

  static String? _decode(List<int> bytes) {
    if (bytes.isEmpty) return null;
    if (bytes.length > maxDocBytes) {
      Log.w('raw', '文件超过 4MB，跳过：${bytes.length}');
      return null;
    }
    try {
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// {mirror} {owner} {repo} {branch} {path} —— 模板里没占位符就返回 null，避免拼出死链。
  static String? renderMirror(String tpl, RepoRef repo, String ref, String encodedPath) {
    if (!tpl.contains('{')) return null;
    final out = tpl
        .replaceAll('{owner}', repo.owner)
        .replaceAll('{repo}', repo.repo)
        .replaceAll('{branch}', ref)
        .replaceAll('{ref}', ref)
        .replaceAll('{path}', encodedPath)
        .replaceAll('{mirror}', '');
    return out.startsWith('http') ? out : null;
  }
}
