import 'package:dio/dio.dart';

import '../../../domain/models/repo_ref.dart';
import '../../../domain/models/tree_snapshot.dart';
import '../../io/logging.dart';

/// §3.1 最末一层网络兜底：API 全挂时直接解析网页目录。
/// 只做正则抠链接，不依赖页面结构稳定；解析不到就返回空，交给缓存层。
class HtmlScrapeApi {
  HtmlScrapeApi(this._dio);

  final Dio _dio;

  Future<TreeSnapshot> crawl(RepoRef repo, String ref, {int maxDepth = 8}) async {
    final entries = <String, TreeEntry>{};
    final seenDirs = <String>{};
    final dirs = <String>[''];
    var visited = 0;

    while (dirs.isNotEmpty && visited < 200) {
      final dir = dirs.removeAt(0);
      if (!seenDirs.add(dir)) continue;
      visited++;
      final found = await _scrape(repo, ref, dir);
      if (found == null) continue;
      for (final blob in found.blobs) {
        entries[blob.path] = blob;
      }
      for (final sub in found.dirs) {
        if (sub.split('/').where((s) => s.isNotEmpty).length <= maxDepth) {
          dirs.add(sub);
        }
      }
    }

    final list = entries.values.toList()..sort((a, b) => a.path.compareTo(b.path));
    return TreeSnapshot(
      ref: ref,
      entries: list,
      fetchedAt: DateTime.now(),
      source: 'html',
      treeSha: '',
      complete: list.isNotEmpty,
    );
  }

  Future<({List<TreeEntry> blobs, List<String> dirs})?> _scrape(RepoRef repo, String ref, String dir) async {
    final url = dir.isEmpty
        ? 'https://github.com/${repo.fullName}/tree/$ref'
        : 'https://github.com/${repo.fullName}/tree/$ref/$dir';
    try {
      final resp = await _dio.get<String>(
        url,
        options: Options(responseType: ResponseType.plain, receiveTimeout: const Duration(seconds: 15)),
      );
      final html = resp.data ?? '';
      return parseDirectoryHtml(html, owner: repo.owner, repo: repo.repo, ref: ref);
    } catch (e) {
      Log.w('html', '目录页抓取失败 $url：$e');
      return null;
    }
  }

  /// 兼容两种页面形态：老版表格 `<tr>` 行、新版锚点列表。
  static ({List<TreeEntry> blobs, List<String> dirs}) parseDirectoryHtml(
    String html, {
    required String owner,
    required String repo,
    required String ref,
  }) {
    final blobs = <TreeEntry>[];
    final dirs = <String>[];
    final seen = <String>{};

    final linkRe = RegExp(
      'href="(?:https://github\\.com)?/$owner/$repo/(blob|tree)/[^/"]+/([^"#?]+)"',
      caseSensitive: false,
    );

    for (final m in linkRe.allMatches(html)) {
      final kind = m.group(1)!.toLowerCase();
      var path = Uri.decodeFull(m.group(2)!);
      if (!seen.add('$kind:$path')) continue;
      if (kind == 'blob') {
        blobs.add(TreeEntry(path: path, sha: '', size: 0));
      } else {
        path = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
        dirs.add(path);
      }
    }
    // 老版表格里链接在 <td> 内，上面已覆盖；再补一次 "路径 + 图标" 的纯文本形态
    if (blobs.isEmpty && dirs.isEmpty) {
      for (final m in RegExp(r'<tr[\s\S]*?</tr>', caseSensitive: false).allMatches(html)) {
        final row = m.group(0)!;
        final hit = RegExp(r'/$owner/$repo/(blob|tree)/[^/]+/([^"#?<]+)').firstMatch(row);
        if (hit == null) continue;
        final path = Uri.decodeFull(hit.group(2)!.trim());
        if (path.isEmpty || !seen.add('${hit.group(1)}:$path')) continue;
        if (hit.group(1) == 'blob') {
          blobs.add(TreeEntry(path: path, sha: '', size: 0));
        } else {
          dirs.add(path);
        }
      }
    }
    return (blobs: blobs, dirs: dirs);
  }
}
