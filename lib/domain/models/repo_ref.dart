/// 仓库坐标解析：接受 https / ssh / 带 .git / 带多余路径的 URL，永不抛。
class RepoRef {
  const RepoRef({required this.owner, required this.repo});

  final String owner;
  final String repo;

  /// 未配置仓库时的占位：任何网络请求都不该发出去。
  static const RepoRef none = RepoRef(owner: '', repo: '');

  bool get isConfigured => owner.isNotEmpty && repo.isNotEmpty;

  static final RegExp _https = RegExp(r'^(?:https?://)?(?:www\.)?github\.com[/:]\s*([^/\s]+)\s*/\s*([^/\s#?]+)', caseSensitive: false);
  static final RegExp _ssh = RegExp(r'^git@github\.com:\s*([^/\s]+)\s*/\s*([^/\s#?]+)', caseSensitive: false);
  static final RegExp _short = RegExp(r'^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$');

  static RepoRef? tryParse(String input) {
    final s = input.trim();
    if (s.isEmpty) return null;
    for (final re in [_ssh, _https, _short]) {
      final m = re.firstMatch(s);
      if (m != null) {
        var repo = m.group(2)!;
        if (repo.endsWith('.git')) repo = repo.substring(0, repo.length - 4);
        if (repo.isEmpty) continue;
        return RepoRef(owner: m.group(1)!, repo: repo);
      }
    }
    return null;
  }

  String get fullName => '$owner/$repo';
  String get htmlUrl => 'https://github.com/$fullName';
  String get apiBase => 'https://api.github.com/repos/$fullName';

  @override
  String toString() => fullName;

  @override
  bool operator ==(Object other) => other is RepoRef && other.owner == owner && other.repo == repo;

  @override
  int get hashCode => Object.hash(owner, repo);
}
