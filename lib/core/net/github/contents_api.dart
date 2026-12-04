import 'package:dio/dio.dart';

import '../../../domain/models/repo_ref.dart';
import '../../../domain/models/tree_snapshot.dart';
import '../../io/logging.dart';

/// §3.1 兜底：Trees 被截断或被限流时，逐目录走 Contents API。
/// 深 12 层、单轮并发 6，避免对 API 打出突发流量。
class ContentsApi {
  ContentsApi(this._dio);

  final Dio _dio;

  Future<TreeSnapshot> fetchRecursive(
    RepoRef repo,
    String ref, {
    int maxDepth = 12,
    int concurrency = 6,
    void Function(int dirsDone)? onProgress,
  }) async {
    final entries = <TreeEntry>[];
    final queue = <String>[''];
    final visited = <String>{};
    var done = 0;

    Future<void> worker() async {
      while (true) {
        final dir = queue.isEmpty ? null : queue.removeAt(0);
        if (dir == null) return;
        if (!visited.add(dir)) continue;
        if (dir.split('/').where((s) => s.isNotEmpty).length > maxDepth) continue;
        try {
          final items = await _list(repo, ref, dir);
          for (final item in items) {
            final type = item['type'];
            final path = item['path'];
            if (path is! String || path.isEmpty) continue;
            if (type == 'dir') {
              if (!visited.contains(path)) queue.add(path);
            } else if (type == 'file') {
              entries.add(
                TreeEntry(path: path, sha: item['sha'] as String? ?? '', size: (item['size'] as num?)?.toInt() ?? 0),
              );
            }
          }
        } catch (e) {
          Log.w('contents', '目录 $dir 拉取失败：$e');
        }
        done++;
        onProgress?.call(done);
      }
    }

    await Future.wait(List<Future<void>>.generate(concurrency.clamp(1, 8), (_) => worker()));

    entries.sort((a, b) => a.path.compareTo(b.path));
    return TreeSnapshot(
      ref: ref,
      entries: entries,
      fetchedAt: DateTime.now(),
      source: 'contents',
      treeSha: '',
      complete: entries.isNotEmpty,
    );
  }

  Future<List<Map<String, dynamic>>> _list(RepoRef repo, String ref, String dir) async {
    final resp = await _dio.get<dynamic>(
      '/repos/${repo.owner}/${repo.repo}/contents/$dir',
      queryParameters: {'ref': ref},
    );
    final data = resp.data;
    if (data is List) {
      return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    // 单文件路径会返回 Map，直接忽略（目录遍历不会走这里）
    return const [];
  }
}
