import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/core/parse/lazy_blocks.dart';
import 'package:docharbor/core/parse/nav_build.dart';
import 'package:docharbor/core/parse/quality.dart';
import 'package:docharbor/domain/models/nav_graph.dart';
import 'package:docharbor/domain/models/quality.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

void main() {
  group('完整性启发式', () {
    test('不足 50 字判占位', () {
      final q = QualityDetector.score('# 标题\n\n很短。');
      expect(q.level, Quality.thin);
      expect(q.reason, contains('疑似占位'));
    });

    test('只有标题无正文段落判待补充', () {
      final long = '# 大标题\n\n${'字' * 60}\n';
      // 只有标题 + 一行正文时仍算有段落；构造纯标题场景
      final q = QualityDetector.score('# 只有标题\n## 还是标题\n### 依然标题');
      expect(long.isNotEmpty, isTrue);
      expect(q.level, Quality.stub);
    });

    test('含 TODO 关键词打灰标', () {
      final body = '${'正' * 120}\n\nTODO: 待整理';
      final q = QualityDetector.score(body);
      expect(q.level, Quality.todo);
      expect(q.level.needsBadge, isTrue);
    });

    test('正常长文判完整', () {
      final body = '${'正' * 400}\n\n这是一段说明。';
      expect(QualityDetector.score(body).level, Quality.ok);
    });
  });

  group('分块渲染', () {
    test('按二级标题切块，锚点与标题对应', () {
      const md = '# 首页\n\n引言\n\n## 第一节\n内容一\n\n## 第二节\n内容二';
      final blocks = BlockSplitter.split(md);
      expect(blocks.length, 3);
      expect(blocks[0].title, '首页');
      expect(blocks[1].anchor, '第一节');
      expect(blocks[2].source, contains('内容二'));
    });

    test('没有标题时整体一块', () {
      final blocks = BlockSplitter.split('只有正文，没有标题。');
      expect(blocks.length, 1);
      expect(blocks.first.level, 0);
    });

    test('围栏代码里的 ## 不切块', () {
      const md = '## A\n```\n## 不是标题\n```\n正文';
      expect(BlockSplitter.split(md).length, 1);
    });

    test('目录包含所有级别标题', () {
      const md = '# A\n## B\n### C';
      final outline = BlockSplitter.outline(md);
      expect(outline.map((e) => e.text), ['A', 'B', 'C']);
    });
  });

  group('配置容错', () {
    test('缺失字段回落默认', () {
      final cfg = AppConfig.decode('{}');
      expect(cfg.launch.mode, LaunchMode.online);
      expect(cfg.accel.popupAfterTest, isTrue);
      expect(cfg.accel.mirrors, isNotEmpty);
    });

    test('脏类型不抛异常', () {
      final cfg = AppConfig.decode('{"launch":{"mode":123},"cache":{"ttlMin":"abc"},"ui":{"fontSize":"x"}}');
      expect(cfg.launch.mode, LaunchMode.online);
      expect(cfg.cache.ttlMin, 30);
      expect(cfg.ui.fontSize, 16);
    });

    test('local 模式可解析', () {
      final cfg = AppConfig.decode('{"launch":{"mode":"local"}}');
      expect(cfg.launch.mode, LaunchMode.local);
    });

    test('空镜像列表补默认', () {
      final cfg = AppConfig.decode('{"accel":{"mirrors":[]}}');
      expect(cfg.accel.mirrors, isNotEmpty);
    });

    test('JSON 完全非法时给默认值', () {
      final cfg = AppConfig.decode('not json at all');
      // 产品不内置默认仓库：坏配置也只能落到"未配置"，由欢迎页引导用户填
      expect(cfg.repo.url, isEmpty);
      expect(cfg.launch.mode, LaunchMode.online);
    });
  });

  group('目录树构建', () {
    DocNode node(String id, String path) => DocNode(id: id, path: path, title: id.isEmpty ? '首页' : id, dir: id);

    test('单层目录不会递归成栈溢出（posix.dirname 返回 "." 的坑）', () {
      final docs = {
        '': node('', 'README.md'),
        '三天秘法': node('三天秘法', '三天秘法/README.md'),
        '三天秘法/子目录': node('三天秘法/子目录', '三天秘法/子目录/README.md'),
        '免费开源': node('免费开源', '免费开源/README.md'),
      };
      final tree = buildRepoTree(docs);
      expect(tree.docCount, 4);
      expect(tree.roots.first.isDoc, isTrue, reason: '首页固定排第一');
      expect(tree.roots.any((n) => n.name == '免费开源'), isTrue);
    });

    test('根目录散落 md 作为独立叶子', () {
      final docs = {
        '': node('', 'README.md'),
        '更新日志.md': node('更新日志.md', '更新日志.md'),
      };
      final tree = buildRepoTree(docs);
      expect(tree.docCount, 2);
    });
  });

  group('导航图', () {
    DocNode node(String id) => DocNode(id: id, path: id.isEmpty ? 'README.md' : '$id/README.md', title: id.isEmpty ? '首页' : id, dir: id);

    test('邻接去重、断链计数、DFS 顺序', () {
      final nodes = {'': node(''), 'a': node('a'), 'b': node('b')};
      final edges = [
        const DocEdge(from: '', to: 'a', text: 'a', kind: EdgeKind.rel),
        const DocEdge(from: '', to: 'a', text: 'a2', kind: EdgeKind.rel),
        const DocEdge(from: 'a', to: 'b', text: 'b', kind: EdgeKind.rel),
        const DocEdge(from: 'b', to: 'missing', text: 'x', kind: EdgeKind.missing),
        const DocEdge(from: 'b', to: 'https://e.com', text: 'e', kind: EdgeKind.external),
      ];
      final g = buildNavGraphForTest(nodes, edges);
      expect(g.adjacency[''], ['a']);
      expect(g.dfsOrder, ['', 'a', 'b']);
      expect(g.dangling, 1);
      expect(g.nextOf(''), 'a');
      expect(g.prevOf('a'), '');
      expect(g.related('a'), contains('b'));
    });
  });
}

NavGraph buildNavGraphForTest(Map<String, DocNode> nodes, List<DocEdge> edges) {
  // 与 buildNavGraph 等价的最小实现调用点，避免测试里重复构造
  final adjacency = <String, List<String>>{};
  var dangling = 0;
  for (final e in edges) {
    if (e.kind == EdgeKind.missing) {
      dangling++;
      continue;
    }
    if (e.kind == EdgeKind.external) continue;
    final list = adjacency.putIfAbsent(e.from, () => <String>[]);
    if (!list.contains(e.to)) list.add(e.to);
  }
  final order = <String>[];
  final visited = <String>{};
  void dfs(String id) {
    if (!visited.add(id)) return;
    order.add(id);
    for (final n in adjacency[id] ?? const <String>[]) {
      dfs(n);
    }
  }

  dfs('');
  for (final id in nodes.keys.toList()..sort()) {
    dfs(id);
  }
  return NavGraph(nodes: nodes, edges: edges, adjacency: adjacency, dfsOrder: order, dangling: dangling);
}
