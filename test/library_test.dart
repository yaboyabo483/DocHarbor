import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/io/library_export.dart';
import 'package:docharbor/core/store/db.dart';
import 'package:docharbor/core/store/index_store.dart';
import 'package:docharbor/core/store/library_store.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

/// 离线资料库：切换资料库不能删数据、能列出来、能导出 zip。
void main() {
  AppDb? db;
  var available = true;

  setUpAll(() {
    try {
      db = AppDb(NativeDatabase.memory());
      db!.customStatement('SELECT 1');
    } catch (_) {
      available = false;
      db = null;
    }
  });

  tearDownAll(() async {
    await db?.close();
  });

  Future<void> seed(String repoId, String owner, String name) async {
    final store = Store(db);
    final index = IndexStore(store);
    final snapshot = TreeSnapshot(
      ref: 'main',
      treeSha: 'sha-$repoId',
      entries: const [TreeEntry(path: 'README.md', sha: 'x', size: 10)],
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      source: 'trees',
    );
    await index.saveTree(repoId, snapshot);
    await index.upsertRepo(
      id: repoId,
      owner: owner,
      name: name,
      url: 'https://github.com/$repoId',
      ref: 'main',
      treeSha: 'sha-$repoId',
    );
    await store.x(
      'INSERT OR REPLACE INTO docs(id, repo_id, path, title, dir, sha, bytes, quality, quality_score, fetched_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        const Variable<String>(''),
        Variable<String>(repoId),
        const Variable<String>('README.md'),
        const Variable<String>('首页'),
        const Variable<String>(''),
        const Variable<String>('x'),
        const Variable<int>(7),
        const Variable<String>('ok'),
        const Variable<int>(90),
        const Variable<int>(1700000000000),
      ],
    );
    await store.x(
      'INSERT OR REPLACE INTO doc_bodies(doc_id, repo_id, sha, markdown, bytes, from_cache, cached_at) '
      'VALUES (?, ?, ?, ?, ?, 0, ?)',
      [
        const Variable<String>(''),
        Variable<String>(repoId),
        const Variable<String>('x'),
        const Variable<String>('# hello'),
        const Variable<int>(7),
        const Variable<int>(1700000000000),
      ],
    );
  }

  test('切换资料库不丢数据：两个库都在，删一个不影响另一个', () async {
    if (!available) {
      markTestSkipped('本机没有可加载的 sqlite3 动态库');
      return;
    }
    await seed('acme/alpha', 'acme', 'alpha');
    await seed('acme/beta', 'acme', 'beta');

    final libs = LibraryStore(Store(db));
    final list = await libs.list();
    expect(list.map((e) => e.id), containsAll(['acme/alpha', 'acme/beta']));
    final alpha = list.firstWhere((e) => e.id == 'acme/alpha');
    expect(alpha.displayName, 'acme/alpha');
    expect(alpha.bodies, 1);
    expect(alpha.bodyBytes, 7);

    await libs.purge('acme/beta');
    final after = await libs.list();
    expect(after.map((e) => e.id), ['acme/alpha']);
    expect((await libs.bodies('acme/alpha'))[''], '# hello');
  });

  test('导出 zip：manifest + 正文 + 图片都进包', () async {
    if (!available) {
      markTestSkipped('本机没有可加载的 sqlite3 动态库');
      return;
    }
    final tmp = await Directory.systemTemp.createTemp('docharbor_export_');
    addTearDown(() => tmp.delete(recursive: true));

    // 图片缓存文件：MediaCache 用 sha1(url) 命名
    const url = 'https://raw.githubusercontent.com/acme/alpha/main/a.png';
    final hash = sha1Hex(url);
    await File(File('${tmp.path}/att/$hash').path).parent.create(recursive: true);
    await File('${tmp.path}/att/$hash').writeAsBytes([1, 2, 3, 4]);

    final lib = LibraryInfo(
      id: 'acme/alpha',
      owner: 'acme',
      name: 'alpha',
      url: 'https://github.com/acme/alpha',
      ref: 'main',
      docs: 2,
      bodies: 2,
      bodyBytes: 20,
      attachments: 1,
      attachmentBytes: 4,
      updatedAt: 1700000000000,
    );

    final exporter = LibraryExporter(
      attachmentsDir: Directory('${tmp.path}/att'),
      appVersion: 'test',
    );
    final file = await exporter.export(
      lib: lib,
      bodies: {'': '# hello', 'guide/README': '# guide'},
      docs: const [
        {'id': '', 'path': 'README.md', 'title': '首页'},
        {'id': 'guide/README', 'path': 'guide/README.md', 'title': '指南'},
      ],
      attachments: const [
        {'path': 'a.png', 'url': url, 'missing': 0},
      ],
      targetDir: Directory('${tmp.path}/out'),
    );

    final archive = ZipDecoder().decodeBytes(await file.readAsBytes());
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, containsAll(['manifest.json', 'README.txt', 'docs/README.md', 'docs/guide/README.md', 'media/a.png']));

    final manifest = jsonDecode(utf8.decode(archive.files.firstWhere((f) => f.name == 'manifest.json').content as List<int>));
    expect((manifest['repo'] as Map)['id'], 'acme/alpha');
    expect((manifest['counts'] as Map)['docs'], 2);
    expect((manifest['counts'] as Map)['media'], 1);
  });
}

String sha1Hex(String input) {
  // 与 MediaCache 一致：sha1(utf8(url)) 的十六进制
  final digest = sha1.convert(utf8.encode(input));
  return digest.toString();
}
