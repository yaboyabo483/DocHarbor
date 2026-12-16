import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../../domain/models/repo_ref.dart';
import '../io/download_service.dart';
import '../io/logging.dart';
import '../io/portable_paths.dart';

class OfflineArchiveResult {
  const OfflineArchiveResult({required this.files, required this.bytes, required this.cached});

  final int files;
  final int bytes;
  final bool cached;
}

/// GitHub 仓库整包离线：用加速镜像下载 archive zip，解压到应用数据目录。
/// 解压后正文/图片/附件都直接读本地文件，不再逐篇请求。
class OfflineArchive {
  OfflineArchive({required this.paths, required this.download});

  final AppPaths paths;
  final DownloadService download;

  String _safeRepoId(String repoId) => repoId.replaceAll('/', '__');

  Directory rootFor(String repoId, String ref) {
    final safeRef = Uri.encodeComponent(ref.isEmpty ? 'default' : ref).replaceAll('%', '_');
    return Directory(p.join(paths.offlineDir.path, _safeRepoId(repoId), safeRef));
  }

  File _marker(Directory root) => File(p.join(root.path, '.complete'));

  bool hasArchive(String repoId, String ref) {
    final root = rootFor(repoId, ref);
    return _marker(root).existsSync() && root.existsSync();
  }

  /// 当前 ref 的离线包里是否有这个仓库相对路径；有就返回本地文件。
  File? fileFor(String repoId, String ref, String relativePath) {
    if (repoId.isEmpty || ref.isEmpty || relativePath.isEmpty) return null;
    final root = rootFor(repoId, ref);
    if (!_marker(root).existsSync()) return null;
    final normalized = relativePath.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
    if (normalized.split('/').any((s) => s == '..')) return null;
    final file = File(p.joinAll([root.path, ...normalized.split('/')]));
    return file.existsSync() ? file : null;
  }

  Future<OfflineArchiveResult> ensure({
    required RepoRef repo,
    required String repoId,
    required String ref,
    bool force = false,
    String? archiveUrlOverride,
    String? apiUrlOverride,
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    final root = rootFor(repoId, ref);
    final marker = _marker(root);
    if (!force && marker.existsSync()) {
      var files = 0;
      final lines = await marker.readAsLines();
      if (lines.isNotEmpty) files = int.tryParse(lines.first) ?? 0;
      return OfflineArchiveResult(files: files, bytes: 0, cached: true);
    }

    final zip = File(p.join(paths.cacheDir.path, 'archive_${repoId.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}_${DateTime.now().millisecondsSinceEpoch}.zip'));
    final branch = ref.trim();
    final encodedBranch = branch.split('/').map(Uri.encodeComponent).join('/');
    final archiveUrl = archiveUrlOverride ?? 'https://github.com/${repo.fullName}/archive/refs/heads/$encodedBranch.zip';
    final apiUrl = apiUrlOverride ?? 'https://api.github.com/repos/${repo.fullName}/zipball/${Uri.encodeComponent(branch)}';

    int bytes;
    try {
      bytes = await download.downloadToFile(
        url: archiveUrl,
        apiUrl: apiUrl,
        destination: zip,
        onProgress: onProgress,
        onStatus: onStatus,
      );
      onStatus?.call('正在解压离线仓库…');
      if (await root.exists()) await root.delete(recursive: true);
      await root.create(recursive: true);

      final input = InputFileStream(zip.path);
      final archive = ZipDecoder().decodeBuffer(input);
      var files = 0;
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final rawName = entry.name.replaceAll('\\', '/');
        final parts = rawName.split('/').where((s) => s.isNotEmpty).toList();
        // GitHub archive 最外层固定是 repo-ref/，剥掉后和仓库路径对齐。
        if (parts.length < 2) continue;
        final rel = parts.sublist(1).join('/');
        if (rel.isEmpty || rel.split('/').any((s) => s == '..')) continue;
        final out = File(p.joinAll([root.path, ...rel.split('/')]));
        await out.parent.create(recursive: true);
        final content = entry.content;
        if (content is List<int>) {
          final sink = out.openWrite();
          sink.add(content);
          await sink.close();
        } else if (content is InputStreamBase) {
          await out.writeAsBytes(content.toUint8List());
        } else {
          continue;
        }
        files++;
        if (files % 50 == 0) onStatus?.call('正在解压 $files 个文件…');
      }
      await input.close();
      await marker.writeAsString('$files\n$bytes\n$branch\n');
      return OfflineArchiveResult(files: files, bytes: bytes, cached: false);
    } catch (e, st) {
      Log.e('archive', '离线仓库下载/解压失败', e, st);
      rethrow;
    } finally {
      try {
        if (await zip.exists()) await zip.delete();
      } catch (_) {}
    }
  }
}
