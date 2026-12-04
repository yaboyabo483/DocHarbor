import 'package:dio/dio.dart';

import '../../../domain/models/repo_ref.dart';
import '../../io/logging.dart';

class RepoMeta {
  const RepoMeta({
    required this.defaultBranch,
    this.pushedAt,
    this.sizeKb = 0,
    this.fork = false,
    this.archived = false,
  });

  final String defaultBranch;
  final DateTime? pushedAt;
  final int sizeKb;
  final bool fork;
  final bool archived;

  static const RepoMeta unknown = RepoMeta(defaultBranch: 'main');
}

class ForkInfo {
  const ForkInfo({
    required this.ref,
    required this.updatedAt,
    this.stars = 0,
    this.similarity = 0,
  });

  final RepoRef ref;
  final DateTime updatedAt;
  final int stars;
  final double similarity;

  ForkInfo withSimilarity(double value) =>
      ForkInfo(ref: ref, updatedAt: updatedAt, stars: stars, similarity: value);
}

class RepoApi {
  RepoApi(this._dio);

  final Dio _dio;

  Future<RepoMeta> meta(RepoRef repo) async {
    final resp = await _dio.get<Map<String, dynamic>>('/repos/${repo.fullName}');
    final data = resp.data ?? const <String, dynamic>{};
    return RepoMeta(
      defaultBranch: (data['default_branch'] as String?)?.trim().isNotEmpty == true
          ? data['default_branch'] as String
          : 'main',
      pushedAt: DateTime.tryParse(data['pushed_at'] as String? ?? ''),
      sizeKb: (data['size'] as num?)?.toInt() ?? 0,
      fork: data['fork'] == true,
      archived: data['archived'] == true,
    );
  }

  Future<List<String>> branches(RepoRef repo, {int limit = 20}) async {
    try {
      final resp = await _dio.get<List<dynamic>>(
        '/repos/${repo.fullName}/branches',
        queryParameters: {'per_page': limit},
      );
      return (resp.data ?? [])
          .whereType<Map>()
          .map((e) => e['name'])
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (e) {
      Log.w('repo', '分支列表失败：$e');
      return const [];
    }
  }

  /// 按 updated 倒序取前 N 个 fork，供源链第 3 层接管。
  Future<List<ForkInfo>> forks(RepoRef repo, {int count = 5}) async {
    try {
      final resp = await _dio.get<List<dynamic>>(
        '/repos/${repo.fullName}/forks',
        queryParameters: {'per_page': (count * 4).clamp(10, 100), 'sort': 'newest'},
      );
      final list = <ForkInfo>[];
      for (final raw in resp.data ?? <dynamic>[]) {
        if (raw is! Map) continue;
        final full = raw['full_name'];
        if (full is! String) continue;
        final parsed = RepoRef.tryParse(full);
        if (parsed == null) continue;
        list.add(
          ForkInfo(
            ref: parsed,
            updatedAt: DateTime.tryParse(raw['updated_at'] as String? ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0),
            stars: (raw['stargazers_count'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list.take(count).toList();
    } catch (e) {
      Log.w('repo', 'fork 列表失败：$e');
      return const [];
    }
  }
}

/// 根级条目 Jaccard 相似度：拿 fork 的根级签名和主库缓存签名比，低于阈值要用户确认。
double signatureSimilarity(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final inter = a.intersection(b).length;
  final union = a.union(b).length;
  return union == 0 ? 0 : inter / union;
}
