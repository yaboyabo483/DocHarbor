import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/core/parse/doc_discovery.dart';
import 'package:docharbor/core/parse/file_kind.dart';
import 'package:docharbor/core/parse/link_scan.dart';
import 'package:docharbor/core/parse/nav_build.dart';
import 'package:docharbor/core/parse/tree_index.dart';
import 'package:docharbor/domain/models/nav_graph.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

TreeIndex _index() => TreeIndex(const [
      TreeEntry(path: 'README.md', sha: 'r', size: 100),
      TreeEntry(path: 'docs/README.md', sha: 'd', size: 100),
      TreeEntry(path: 'docs/notes.md', sha: 'n', size: 100),
      TreeEntry(path: 'docs/Main.java', sha: 'j', size: 200),
      TreeEntry(path: 'files/x.bin', sha: 'b', size: 300),
      TreeEntry(path: 'files/y.pdf', sha: 'p', size: 400),
      TreeEntry(path: 'files/sub/z.txt', sha: 't', size: 50),
    ]);

void main() {
  group('文件类型判定', () {
    test('代码/说明是文本，apk/pdf 是二进制，图片单独处理', () {
      expect(FileKinds.of('a/b/Main.java'), FileKind.text);
      expect(FileKinds.of('scripts/run.py'), FileKind.text);
      expect(FileKinds.of('README.md'), FileKind.markdown);
      expect(FileKinds.of('LICENSE'), FileKind.text);
      expect(FileKinds.of('a/doc.pdf'), FileKind.binary);
      expect(FileKinds.of('a/app.apk'), FileKind.binary);
      expect(FileKinds.of('img/cover.png'), FileKind.image);
      expect(FileKinds.of('huge.txt', size: 5 * 1024 * 1024), FileKind.binary);
    });
  });

  group('宽容目录树', () {
    final index = _index();
    final docs = discoverDocs(index).docs;

    test('目录全部入树，纯文件目录仍可点开', () {
      final tree = buildRepoTree(docs, index: index, showFiles: true);
      final files = tree.roots.where((n) => n.path == 'files').toList();
      expect(files, hasLength(1));
      expect(files.first.isFolder, isTrue);
      expect(files.first.isDoc, isFalse);
      expect(files.first.children.map((e) => e.name), containsAll(['x.bin', 'y.pdf']));
      expect(tree.fileCount, 5);
    });

    test('严格模式不显示文件节点，但保留目录', () {
      final tree = buildRepoTree(docs, index: index, showFiles: false);
      final files = tree.roots.firstWhere((n) => n.path == 'files');
      expect(files.isFolder, isTrue);
      expect(files.children.any((n) => n.isFile), isFalse);
      expect(tree.fileCount, 0);
    });

    test('带 README 的目录本身是文章，同时保留子节点', () {
      final tree = buildRepoTree(docs, index: index, showFiles: true);
      final d = tree.roots.firstWhere((n) => n.path == 'docs');
      expect(d.isDoc, isTrue);
      expect(d.children.any((n) => n.name == 'Main.java'), isTrue);
    });
  });

  group('目录链接', () {
    final index = _index();
    final docs = discoverDocs(index);
    final resolver = LinkResolver(
      owner: 'o',
      repo: 'r',
      index: index,
      pathToDocId: docs.pathToDocId,
    );

    test('链接到没有 README 的目录时返回目录，而不是断链', () {
      final link = resolver.resolve('README.md', 'files/', fromDocId: '');
      expect(link.kind, isNot(EdgeKind.missing));
      expect(link.isFolder, isTrue);
      expect(link.path, 'files');
    });

    test('目录/README.md 死链回落到该目录', () {
      final link = resolver.resolve('README.md', 'files/README.md', fromDocId: '');
      expect(link.isFolder, isTrue);
      expect(link.path, 'files');
    });

    test('tree 形式的有效 README 链接仍然打开文章', () {
      final link = resolver.resolve('README.md', 'docs/README.md/', fromDocId: '');
      expect(link.isFolder, isFalse);
      expect(link.docId, 'docs');
    });

    test('真正不存在的目录仍然是断链', () {
      final link = resolver.resolve('README.md', 'nope/README.md', fromDocId: '');
      expect(link.kind, EdgeKind.missing);
    });

    test('普通文件仍然作为附件返回', () {
      final link = resolver.resolve('README.md', 'files/x.bin', fromDocId: '');
      expect(link.isAttachment, isTrue);
      expect(link.path, 'files/x.bin');
    });
  });

  test('浏览配置有默认值并能往返 JSON', () {
    final cfg = AppConfig.defaults();
    expect(cfg.browse.lenient, isFalse);
    final changed = cfg.copyWith(browse: cfg.browse.copyWith(lenient: true, downloadDir: '/tmp/x'));
    final decoded = AppConfig.decode(changed.toPrettyJson());
    expect(decoded.browse.lenient, isTrue);
    expect(decoded.browse.downloadDir, '/tmp/x');
  });
}
