import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/parse/doc_discovery.dart';
import 'package:docharbor/core/parse/tree_index.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

TreeEntry b(String path, {int size = 100}) => TreeEntry(path: path, sha: 'sha-$path', size: size);

void main() {
  /// 这是 §3.2 的核心：不认目录名，只认"目录里有没有 README"。
  test('有 README 的目录成为文档节点，其余文件成为附件', () {
    final index = TreeIndex([
      b('README.md'),
      b('更新日志.md', size: 66026),
      b('三天秘法/README.md'),
      b('三天秘法/入门.png'),
      b('三天秘法/讲义.pdf'),
      b('三天秘法/子目录/README.md'),
    ]);
    final d = discoverDocs(index);

    expect(d.docs.containsKey(''), isTrue, reason: '根 README = 首页');
    expect(d.docs.containsKey('三天秘法'), isTrue);
    expect(d.docs.containsKey('三天秘法/子目录'), isTrue);
    expect(d.orphanGroups, isEmpty);

    final rootAttachments = d.attachments[''] ?? const [];
    expect(rootAttachments.map((a) => a.path), contains('更新日志.md'));
    expect(rootAttachments.map((a) => a.kind), contains('doc'));
  });

  test('根目录散落 md 也算文档，且与首页并存', () {
    final index = TreeIndex([b('README.md'), b('a.md'), b('b.md')]);
    final d = discoverDocs(index);
    expect(d.docs.keys, containsAll(['', 'a.md', 'b.md']));
    expect(d.pathToDocId['a.md'], 'a.md');
  });

  test('没有 README 的目录记为纯分组，不产生文档', () {
    final index = TreeIndex([b('README.md'), b('空目录/占位.txt'), b('空目录/子/文件.md')]);
    final d = discoverDocs(index);
    expect(d.orphanGroups, containsAll(['空目录', '空目录/子']));
    expect(d.docs.keys, ['']);
  });

  test('图片附件被标记为 image（可内联）', () {
    final index = TreeIndex([b('图集/README.md'), b('图集/1.jpg'), b('图集/2.PNG')]);
    final d = discoverDocs(index);
    final atts = d.attachments['图集']!;
    expect(atts.length, 2);
    expect(atts.every((a) => a.kind == 'image'), isTrue);
    expect(atts.every((a) => a.canInline), isTrue);
  });

  test('readme 大小写与扩展名变体都能识别', () {
    for (final name in ['ReadMe.MD', 'readme.md', 'README.markdown']) {
      final index = TreeIndex([b('docs/$name'), b('docs/x.txt')]);
      final d = discoverDocs(index);
      expect(d.docs.keys, contains('docs'), reason: name);
      expect(d.docs['docs']!.path, 'docs/$name');
    }
  });

  test('标题优先取 H1，超长截断', () {
    expect(titleFromMarkdown('# 三天秘法\n正文'), '三天秘法');
    expect(titleFromMarkdown('## 二级不是标题') , isNull);
    expect(titleFromMarkdown('# ${'长' * 100}')!.length, 80);
    expect(titleFromMarkdown('没有标题'), isNull);
  });

  test('树索引大小写回查与根签名', () {
    final index = TreeIndex([b('A/B.MD'), b('a/c.txt')]);
    expect(index.resolveCaseInsensitive('a/b.md'), 'A/B.MD');
    expect(index.rootSignature(), contains('A/'));
    expect(index.blobsIn('A'), isNotEmpty);
  });
}
