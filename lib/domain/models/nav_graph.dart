import 'tree_snapshot.dart';

enum EdgeKind { rel, abs, anchorOnly, external, missing }

class DocEdge {
  const DocEdge({
    required this.from,
    required this.to,
    required this.text,
    required this.kind,
    this.anchor,
    this.raw,
  });

  final String from;

  /// kind == external 时是原始 URL；missing 时是被指向的（不存在的）规范化路径。
  final String to;
  final String? anchor;
  final String text;
  final EdgeKind kind;
  final String? raw;

  bool get navigable => kind != EdgeKind.missing && kind != EdgeKind.external;

  Map<String, dynamic> toJson() => {
        'from': from,
        'to': to,
        'anchor': anchor,
        'text': text,
        'kind': kind.name,
        'raw': raw,
      };

  factory DocEdge.fromJson(Map<String, dynamic> j) => DocEdge(
        from: j['from'] as String? ?? '',
        to: j['to'] as String? ?? '',
        anchor: j['anchor'] as String?,
        text: j['text'] as String? ?? '',
        kind: EdgeKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => EdgeKind.rel),
        raw: j['raw'] as String?,
      );
}

/// 导航图：nodes + edges + adjacency，外加一次 DFS 定序供上一页/下一页。
class NavGraph {
  NavGraph({
    required this.nodes,
    required this.edges,
    required this.adjacency,
    required this.dfsOrder,
    required this.dangling,
  });

  final Map<String, DocNode> nodes;
  final List<DocEdge> edges;
  final Map<String, List<String>> adjacency;
  final List<String> dfsOrder;
  final int dangling;

  static final NavGraph empty = NavGraph(
    nodes: const {},
    edges: const [],
    adjacency: const {},
    dfsOrder: const [],
    dangling: 0,
  );

  bool get isEmpty => nodes.isEmpty;

  DocNode? node(String id) => nodes[id];

  String? prevOf(String id) {
    final i = dfsOrder.indexOf(id);
    if (i <= 0) return null;
    return dfsOrder[i - 1];
  }

  String? nextOf(String id) {
    final i = dfsOrder.indexOf(id);
    if (i < 0 || i >= dfsOrder.length - 1) return null;
    return dfsOrder[i + 1];
  }

  /// 相关文档：2 跳内加权（出边 1.0 / 被指 0.6 / 共邻 0.4），同分按路径字典序稳定排序。
  List<String> related(String id, {int k = 5}) {
    final scores = <String, double>{};
    final out = adjacency[id] ?? const <String>[];
    for (final t in out) {
      if (t == id) continue;
      scores[t] = (scores[t] ?? 0) + 1.0;
    }
    for (final e in edges) {
      if (e.kind == EdgeKind.external || e.kind == EdgeKind.missing) continue;
      if (e.to == id && e.from != id) {
        scores[e.from] = (scores[e.from] ?? 0) + 0.6;
      }
      if (out.contains(e.from) && e.to != id && e.to != e.from) {
        scores[e.to] = (scores[e.to] ?? 0) + 0.4;
      }
    }
    final ranked = scores.entries.where((e) => nodes.containsKey(e.key)).toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return ranked.take(k).map((e) => e.key).toList();
  }
}
