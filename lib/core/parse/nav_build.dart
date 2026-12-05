import 'package:path/path.dart' as p;

import '../../domain/models/nav_graph.dart';
import '../../domain/models/tree_snapshot.dart';
import 'tree_index.dart';

class RepoTreeNode {
  RepoTreeNode.folder({required this.name, required this.path, this.doc})
      : file = null;

  RepoTreeNode.leaf(DocNode this.doc)
      : name = doc.title,
        path = doc.id,
        file = null;

  RepoTreeNode.file(TreeEntry this.file)
      : name = file.name,
        path = file.path,
        doc = null;

  final String name;
  final String path;

  /// 非空表示这个目录带 README（点名字打开文章）；为空表示纯目录。
  final DocNode? doc;

  /// 非空表示这是目录里的一个文件节点（宽容模式）。
  final TreeEntry? file;

  final List<RepoTreeNode> children = [];

  bool get isDoc => doc != null;
  bool get isFile => file != null;
  bool get isFolder => file == null;
  bool get hasChildren => children.isNotEmpty;

  int get docCount => (isDoc ? 1 : 0) + children.fold<int>(0, (a, b) => a + b.docCount);
  int get fileCount => (isFile ? 1 : 0) + children.fold<int>(0, (a, b) => a + b.fileCount);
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
///
/// [index] 非空时按完整仓库树构建：每个目录都是可展开节点，带 README 的目录
/// 点名字打开文章；[showFiles] 为 true（宽容模式）时把非 README 文件也挂进树。
/// 不传 index 时保持旧的"只按文档建树"行为，供既有调用与单测使用。
RepoTree buildRepoTree(
  Map<String, DocNode> docs, {
  TreeIndex? index,
  bool showFiles = false,
}) {
  if (index != null) return _buildFullTree(docs, index, showFiles: showFiles);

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
      rootFolder.children.add(RepoTreeNode.leaf(doc));
    } else if (id.isEmpty) {
      rootNodes.insert(0, RepoTreeNode.leaf(doc));
    } else {
      final parent = folderFor(_parentOf(id));
      if (parent.children.any((c) => c.isDoc && c.path == id)) continue;
      parent.children.add(RepoTreeNode.leaf(doc));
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

RepoTree _buildFullTree(Map<String, DocNode> docs, TreeIndex index, {required bool showFiles}) {
  final docByDir = <String, DocNode>{};
  final standaloneDocs = <DocNode>[];
  final docPaths = <String>{};
  for (final doc in docs.values) {
    docPaths.add(doc.path);
    if (doc.id == doc.path) {
      standaloneDocs.add(doc);
    } else {
      docByDir[doc.id] = doc;
    }
  }

  final folders = <String, RepoTreeNode>{};
  final roots = <RepoTreeNode>[];

  RepoTreeNode folderFor(String dir) {
    final existing = folders[dir];
    if (existing != null) return existing;
    final node = RepoTreeNode.folder(
      name: p.posix.basename(dir),
      path: dir,
      doc: docByDir[dir],
    );
    folders[dir] = node;
    final parent = _parentOf(dir);
    if (parent.isEmpty) {
      roots.add(node);
    } else {
      folderFor(parent).children.add(node);
    }
    return node;
  }

  // 必须先建目录再挂文件，否则父目录尚未存在时 children 会丢。
  for (final dir in index.dirs) {
    folderFor(dir);
  }

  if (showFiles) {
    for (final dir in <String>['', ...index.dirs]) {
      final children = dir.isEmpty ? roots : folderFor(dir).children;
      for (final blobPath in index.blobsIn(dir)) {
        if (docPaths.contains(blobPath)) continue;
        children.add(RepoTreeNode.file(index.blob(blobPath)!));
      }
    }
  }

  // 首页固定排最前；根目录散落的 md 作为独立叶子。
  final rootDoc = docByDir[''];
  final standalone = [...standaloneDocs]
    ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  final rest = [...roots]
    ..sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  final orderedRoots = <RepoTreeNode>[
    if (rootDoc != null) RepoTreeNode.leaf(rootDoc),
    for (final d in standalone) RepoTreeNode.leaf(d),
    ...rest,
  ];

  // 极端情况：仓库根目录只有文件、没有 README / 子目录且当前是严格模式。
  // 给一个可点的"资料库"根节点，保证还能进文件列表。
  if (orderedRoots.isEmpty) {
    final root = RepoTreeNode.folder(name: '资料库', path: '');
    if (showFiles) {
      for (final blobPath in index.blobsIn('')) {
        if (docPaths.contains(blobPath)) continue;
        root.children.add(RepoTreeNode.file(index.blob(blobPath)!));
      }
    }
    orderedRoots.add(root);
  }

  void sortAll(RepoTreeNode node) {
    node.children.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      if (a.isDoc != b.isDoc) return a.isDoc ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    for (final c in node.children) {
      sortAll(c);
    }
  }

  for (final n in orderedRoots) {
    sortAll(n);
  }
  return RepoTree(roots: orderedRoots);
}

class RepoTree {
  const RepoTree({required this.roots});

  final List<RepoTreeNode> roots;

  static const RepoTree empty = RepoTree(roots: []);

  int get docCount => roots.fold<int>(0, (a, b) => a + b.docCount);
  int get fileCount => roots.fold<int>(0, (a, b) => a + b.fileCount);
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
