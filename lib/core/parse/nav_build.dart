import 'package:path/path.dart' as p;

import '../../domain/models/nav_graph.dart';
import '../../domain/models/tree_snapshot.dart';

class RepoTreeNode {
  RepoTreeNode.folder({required this.name, required this.path})
      : doc = null;

  RepoTreeNode.leaf(this.doc)
      : name = doc!.title,
        path = doc.id;

  final String name;
  final String path;

  /// 非空表示这是可点开的文档节点；为空表示纯分组。
  final DocNode? doc;
  final List<RepoTreeNode> children = [];

  bool get isDoc => doc != null;

  int get docCount => isDoc ? 1 : children.fold<int>(0, (a, b) => a + b.docCount);
}

/// posix.dirname('x') 返回 '.'（不是 ''），直接递归建父目录会自我循环成栈溢出。
/// 统一在这里把 '.'、'/'、空串都归到根。
String _parentOf(String dir) {
  if (dir.isEmpty) return '';
  final parent = p.posix.dirname(dir);
  if (parent == '.' || parent == '/' || parent == dir) return '';
  return parent;
}

/// 目录树完全由运行时解析结果生成：没有 README 的目录自动成为分组，不做任何路径约定。
RepoTree buildRepoTree(Map<String, DocNode> docs) {
  final rootNodes = <RepoTreeNode>[];
  final folders = <String, RepoTreeNode>{};

  RepoTreeNode folderFor(String dir) {
    if (dir.isEmpty) {
      return folders.putIfAbsent('', () => RepoTreeNode.folder(name: '资料库', path: ''));
    }
    final existing = folders[dir];
    if (existing != null) return existing;
    final parent = folderFor(_parentOf(dir));
    final node = RepoTreeNode.folder(name: p.posix.basename(dir), path: dir);
    folders[dir] = node;
    parent.children.add(node);
    return node;
  }

  final rootFolder = folderFor('');
  final sortedIds = docs.keys.toList()..sort();
  for (final id in sortedIds) {
    final doc = docs[id]!;
    if (id == doc.path) {
      // 根目录散落的 md：直接挂在根
      rootFolder.children.add(RepoTreeNode.leaf(doc));
    } else if (id.isEmpty) {
      // 首页：永远排最前
      rootNodes.insert(0, RepoTreeNode.leaf(doc));
    } else {
      final parent = folderFor(_parentOf(id));
      final leaf = RepoTreeNode.leaf(doc);
      // 同目录多个 README 时按名字去重，避免两个"首页"
      if (parent.children.any((c) => c.isDoc && c.path == id)) continue;
      parent.children.add(leaf);
    }
  }

  rootNodes.addAll(rootFolder.children.where((n) => n.isDoc || n.children.isNotEmpty));

  void sortAll(RepoTreeNode node) {
    node.children.sort((a, b) {
      if (a.isDoc != b.isDoc) return a.isDoc ? 1 : -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    for (final c in node.children) {
      sortAll(c);
    }
  }

  for (final n in rootNodes) {
    sortAll(n);
  }
  return RepoTree(roots: rootNodes);
}

class RepoTree {
  const RepoTree({required this.roots});

  final List<RepoTreeNode> roots;

  static const RepoTree empty = RepoTree(roots: []);

  int get docCount => roots.fold<int>(0, (a, b) => a + b.docCount);
}

/// 邻接表 + DFS 定序；边序即文档里链接出现的顺序（阅读顺序最接近作者意图）。
NavGraph buildNavGraph({
  required Map<String, DocNode> nodes,
  required List<DocEdge> edges,
}) {
  final adjacency = <String, List<String>>{};
  var dangling = 0;
  for (final e in edges) {
    if (e.kind == EdgeKind.missing) {
      dangling++;
      continue;
    }
    if (e.kind == EdgeKind.external || e.kind == EdgeKind.anchorOnly) continue;
    if (!nodes.containsKey(e.to) || e.to == e.from) continue;
    final list = adjacency.putIfAbsent(e.from, () => <String>[]);
    if (!list.contains(e.to)) list.add(e.to);
  }

  final order = <String>[];
  final visited = <String>{};

  void dfs(String id) {
    if (!visited.add(id)) return;
    order.add(id);
    for (final next in adjacency[id] ?? const <String>[]) {
      dfs(next);
    }
  }

  if (nodes.containsKey('')) {
    dfs('');
  }
  final rest = nodes.keys.toList()..sort();
  for (final id in rest) {
    dfs(id);
  }

  return NavGraph(
    nodes: nodes,
    edges: edges,
    adjacency: adjacency,
    dfsOrder: order,
    dangling: dangling,
  );
}
