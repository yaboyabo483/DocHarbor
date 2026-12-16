import 'package:dio/dio.dart';

import '../../../domain/models/repo_ref.dart';
import '../../../domain/models/tree_snapshot.dart';
import '../../io/logging.dart';

class TreesFetch {
  const TreesFetch({this.snapshot, this.notModified = false, this.etag});

  final TreeSnapshot? snapshot;
  final bool notModified;
  final String? etag;
}

/// §3.1 首选：一次递归拿全量文件树。7MB / 10 万条上限用 truncated 与长度双判。
class TreesApi {
  TreesApi(this._dio);

  final Dio _dio;

  static const int maxEntries = 100000;

  Future<TreesFetch> fetch(RepoRef repo, String ref, {String? etag}) async {
    final options = Options(
      receiveTimeout: const Duration(seconds: 30),
      headers: {
        if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
      },
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      '/repos/${repo.owner}/${repo.repo}/git/trees/${Uri.encodeComponent(ref)}',
      queryParameters: const {'recursive': 1},
      options: options,
    );
    if (resp.statusCode == 304) {
      return TreesFetch(notModified: true, etag: etag);
    }

    final data = resp.data;
    if (data == null) return const TreesFetch();

    final rawTree = data['tree'];
    final truncated = data['truncated'] == true;
    if (rawTree is! List) return const TreesFetch();

    final entries = <TreeEntry>[];
    var incomplete = truncated;
    for (final node in rawTree) {
      if (node is! Map) continue;
      final type = node['type'];
      if (type != 'blob') continue;
      final path = node['path'];
      if (path is! String || path.isEmpty) continue;
      entries.add(
        TreeEntry(
          path: path,
          sha: node['sha'] as String? ?? '',
          size: (node['size'] as num?)?.toInt() ?? 0,
        ),
      );
      if (entries.length > maxEntries) {
        incomplete = true;
        break;
      }
    }

    if (entries.isEmpty) return const TreesFetch();

    final responseEtag = resp.headers.value('etag');
    if (incomplete) {
      Log.w('trees', '树不完整（truncated=$truncated，entry=${entries.length}），将降级 Contents');
    }

    return TreesFetch(
      snapshot: TreeSnapshot(
        ref: ref,
        entries: entries,
        fetchedAt: DateTime.now(),
        source: incomplete ? 'trees-partial' : 'trees',
        treeSha: data['sha'] as String? ?? ref,
        complete: !incomplete,
      ),
      etag: responseEtag,
    );
  }
}
