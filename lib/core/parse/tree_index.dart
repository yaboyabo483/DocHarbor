import '../../domain/models/tree_snapshot.dart';

/// 文件树的内存索引：路径 → blob、目录 → 直接子文件、大小写不敏感回查。
/// 2000 个节点也只占几百 KB，全部放内存，不查库。
class TreeIndex {
  TreeIndex(List<TreeEntry> entries) {
    for (final e in entries) {
      if (!e.isBlob) continue;
      byPath[e.path] = e;
      lowerToPath.putIfAbsent(e.path.toLowerCase(), () => e.path);
      childBlobs.putIfAbsent(e.dir, () => <String>[]).add(e.path);
      _registerDir(e.dir);
    }
    for (final list in childBlobs.values) {
      list.sort();
    }
  }

  final Map<String, TreeEntry> byPath = {};
  final Map<String, String> lowerToPath = {};
  final Map<String, List<String>> childBlobs = {};
  final Set<String> dirs = {};

  void _registerDir(String dir) {
    if (dir.isEmpty) return;
    var current = dir;
    while (current.isNotEmpty) {
      if (!dirs.add(current)) break;
      final i = current.lastIndexOf('/');
      current = i < 0 ? '' : current.substring(0, i);
    }
  }

  int get blobCount => byPath.length;

  TreeEntry? blob(String path) => byPath[path];

  bool hasBlob(String path) => byPath.containsKey(path);

  bool hasDir(String dir) => dirs.contains(dir);

  /// 大小写不敏感命中：GitHub 上改过大小写的 README 很常见。
  String? resolveCaseInsensitive(String path) {
    final direct = byPath.containsKey(path) ? path : null;
    if (direct != null) return direct;
    final lower = lowerToPath[path.toLowerCase()];
    if (lower != null && byPath.containsKey(lower)) return lower;
    final dirLower = path.toLowerCase();
    for (final d in dirs) {
      if (d.toLowerCase() == dirLower) return d;
    }
    return null;
  }

  List<String> blobsIn(String dir) => childBlobs[dir] ?? const [];

  List<String> childDirs(String dir) {
    final prefix = dir.isEmpty ? '' : '$dir/';
    return dirs.where((d) => d.startsWith(prefix) && !d.substring(prefix.length).contains('/')).toList()
      ..sort();
  }

  /// 根级条目签名：fork / 镜像接管前的相似度判定用。
  Set<String> rootSignature() {
    final out = <String>{};
    for (final p in blobsIn('')) {
      out.add(p);
    }
    for (final d in childDirs('')) {
      out.add('$d/');
    }
    return out;
  }
}
