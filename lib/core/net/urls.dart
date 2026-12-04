import '../../domain/models/repo_ref.dart';

/// URL 只有这一处拼装，镜像/raw/api 三套取法都从这里出，避免各写一套编码。
class Urls {
  Urls._();

  static String encodePath(String path) => path.split('/').map(Uri.encodeComponent).join('/');

  static String raw(RepoRef repo, String ref, String path) =>
      'https://raw.githubusercontent.com/${repo.fullName}/$ref/${encodePath(path)}';

  static String apiContents(RepoRef repo, String ref, String path) =>
      'https://api.github.com/repos/${repo.fullName}/contents/${encodePath(path)}?ref=${Uri.encodeQueryComponent(ref)}';

  static String blob(RepoRef repo, String ref, String path) =>
      'https://github.com/${repo.fullName}/blob/$ref/${encodePath(path)}';

  static String apiRepo(RepoRef repo) => 'https://api.github.com/repos/${repo.fullName}';

  /// 相对图片路径 → raw URL（图片必须走 raw 域，且经 Adapter 加速）。
  static String image(RepoRef repo, String ref, String path) => raw(repo, ref, path);

  /// jsDelivr：GitHub 仓库的公开 CDN 镜像，不占 API 配额，国内通常可用。
  static String jsDelivr(RepoRef repo, String ref, String path) =>
      'https://cdn.jsdelivr.net/gh/${repo.fullName}@$ref/${encodePath(path)}';

  /// Contents API 的 raw 媒体类型：需要 token，但只要能读仓库就一定通。
  static String apiRaw(RepoRef repo, String ref, String path) =>
      'https://api.github.com/repos/${repo.fullName}/contents/${encodePath(path)}?ref=${Uri.encodeQueryComponent(ref)}';

  /// 把 raw 地址还原成 (owner, repo, ref, path)；不是 raw 地址就返回 null。
  static ({String owner, String repo, String ref, String path})? parseRaw(String raw) {
    final m = RegExp(r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$').firstMatch(raw);
    if (m == null) return null;
    return (
      owner: m.group(1)!,
      repo: m.group(2)!,
      ref: m.group(3)!,
      path: m.group(4)!,
    );
  }

  /// raw → jsDelivr（不改文件名编码，交给 CDN 处理）。
  static String jsDelivrFromRaw(String raw) {
    final it = parseRaw(raw);
    if (it == null) return '';
    return 'https://cdn.jsdelivr.net/gh/${it.owner}/${it.repo}@${it.ref}/${it.path}';
  }

  /// raw → API contents（需要 token 时由调用方选对 client）。
  static String apiRawFromRaw(String raw) {
    final it = parseRaw(raw);
    if (it == null) return '';
    return 'https://api.github.com/repos/${it.owner}/${it.repo}/contents/${it.path}'
        '?ref=${Uri.encodeQueryComponent(it.ref)}';
  }
}
