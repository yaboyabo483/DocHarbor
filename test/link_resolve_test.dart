import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/parse/link_scan.dart';
import 'package:docharbor/core/parse/tree_index.dart';
import 'package:docharbor/domain/models/nav_graph.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

TreeIndex _index() => TreeIndex(const [
      TreeEntry(path: 'README.md', sha: 'a'),
      TreeEntry(path: '更新日志.md', sha: 'b'),
      TreeEntry(path: '三天秘法/README.md', sha: 'c'),
      TreeEntry(path: '三天秘法/入门.md', sha: 'd'),
      TreeEntry(path: '三天秘法/图.png', sha: 'e'),
      TreeEntry(path: '免费开源/README.md', sha: 'f'),
      TreeEntry(path: '空目录/占位.txt', sha: 'g'),
    ]);

LinkResolver _resolver() => LinkResolver(
      owner: 'acme',
      repo: 'handbook',
      index: _index(),
      pathToDocId: const {
        'README.md': '',
        '更新日志.md': '更新日志.md',
        '三天秘法/README.md': '三天秘法',
        '免费开源/README.md': '免费开源',
      },
    );

void main() {
  final r = _resolver();

  test('相对 ./ 解析到同目录 README', () {
    final link = r.resolve('三天秘法/README.md', './入门.md', fromDocId: '三天秘法');
    expect(link.kind, EdgeKind.rel);
    expect(link.path, '三天秘法/入门.md');
    expect(link.docId, isNull); // 非 README 的 md 不是文档节点
    expect(link.isAttachment, isTrue);
  });

  test('相对 ../ 跨目录', () {
    final link = r.resolve('三天秘法/README.md', '../免费开源/README.md', fromDocId: '三天秘法');
    expect(link.docId, '免费开源');
    expect(link.kind, EdgeKind.rel);
  });

  test('根路径绝对链接', () {
    final link = r.resolve('三天秘法/README.md', '/README.md', fromDocId: '三天秘法');
    expect(link.kind, EdgeKind.abs);
    expect(link.docId, '');
  });

  test('目录链接自动补 README', () {
    final link = r.resolve('README.md', '三天秘法/', fromDocId: '');
    expect(link.docId, '三天秘法');
    expect(link.path, '三天秘法/README.md');
  });

  test('大小写不敏感', () {
    final link = r.resolve('README.md', '三天秘法/readme.MD', fromDocId: '');
    expect(link.docId, '三天秘法');
  });

  test('断链标记 missing 并保留规范化路径', () {
    final link = r.resolve('README.md', '不存在的目录/x.md', fromDocId: '');
    expect(link.kind, EdgeKind.missing);
    expect(link.path, '不存在的目录/x.md');
  });

  test('锚点链接指向自身', () {
    final link = r.resolve('三天秘法/README.md', '#用法', fromDocId: '三天秘法');
    expect(link.kind, EdgeKind.anchorOnly);
    expect(link.docId, '三天秘法');
    expect(link.anchor, '用法');
  });

  test('带锚点的相对链接拆成 path + anchor', () {
    final link = r.resolve('README.md', '三天秘法/README.md#入门', fromDocId: '');
    expect(link.docId, '三天秘法');
    expect(link.anchor, '入门');
  });

  test('外链不当作仓库路径', () {
    final link = r.resolve('README.md', 'https://example.com/a.md', fromDocId: '');
    expect(link.kind, EdgeKind.external);
    expect(link.docId, isNull);
  });

  test('同仓库 GitHub 绝对 URL 转内部路径', () {
    final link = r.resolve(
      'README.md',
      'https://github.com/acme/handbook/blob/main/%E5%85%8D%E8%B4%B9%E5%BC%80%E6%BA%90/README.md',
      fromDocId: '',
    );
    expect(link.kind, EdgeKind.abs);
    expect(link.docId, '免费开源');
  });

  test('越界 ../ 判为断链', () {
    final link = r.resolve('README.md', '../../etc/passwd', fromDocId: '');
    expect(link.kind, EdgeKind.missing);
  });

  test('代码块里的伪链接不产生边', () {
    final links = LinkScanner.scan('```\n[a](b.md)\n```\n[真](c.md)');
    expect(links.length, 1);
    expect(links.first.href, 'c.md');
  });

  test('引用式链接也能解析', () {
    final links = LinkScanner.scan('[文字][ref]\n\n[ref]: ./x.md');
    expect(links.length, 1);
    expect(links.first.href, './x.md');
  });
}
