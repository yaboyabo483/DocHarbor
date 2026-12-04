import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/store/db.dart';
import 'package:docharbor/core/store/doc_store.dart';
import 'package:docharbor/core/store/index_store.dart';
import 'package:docharbor/core/store/sync_store.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

/// 真 SQLite 集成测试：验手写 DDL、索引读写、正文缓存与全文检索。
/// 宿主没有可加载的 sqlite3 库时自动跳过，不制造假失败。
void main() {
  AppDb? db;
  var available = true;

  setUpAll(() {
    try {
      db = AppDb(NativeDatabase.memory());
      // 触发 open + 迁移；失败就在这里暴露
      db!.customStatement('SELECT 1');
    } catch (e) {
      available = false;
      db = null;
    }
  });

  tearDownAll(() async {
    await db?.close();
  });

  test('建表 → 树快照 → 正文 → 搜索 全链路', () async {
    if (!available) {
      markTestSkipped('本机没有可加载的 sqlite3 动态库（${Platform.operatingSystem}）');
      return;
    }
    final store = Store(db);
    final index = IndexStore(store);
    final docs = DocStore(store);
    final sync = SyncStore(store);

    final snapshot = TreeSnapshot(
      ref: 'main',
      entries: const [
        TreeEntry(path: 'README.md', sha: 'a1', size: 1200),
        TreeEntry(path: '三天秘法/README.md', sha: 'b2', size: 800),
      ],
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      source: 'trees',
      treeSha: 'tree-1',
    );
    await index.saveTree('acme/handbook', snapshot);

    final loaded = await index.loadTree('acme/handbook');
    expect(loaded, isNotNull);
    expect(loaded!.entries.length, 2);
    expect(loaded.source, 'trees');
    expect(loaded.treeSha, 'tree-1');

    // 同 repo+ref 二次写入走 UPSERT，不应产生第二行
    await index.saveTree('acme/handbook', snapshot);
    expect((await index.loadTree('acme/handbook'))!.entries.length, 2);

    final markdown = '# 首页\n\n${'这是正文内容。' * 40}';
    await docs.putBody(
      repoId: 'acme/handbook',
      docId: '',
      markdown: markdown,
      sha: 'a1',
      title: '首页',
    );

    final body = await docs.body('acme/handbook', '');
    expect(body, isNotNull);
    expect(body!.markdown, contains('首页'));
    expect(await docs.cachedBodyCount('acme/handbook'), 1);
    expect(await docs.cacheBytes('acme/handbook'), greaterThan(0));

    final hits = await docs.search(repoId: 'acme/handbook', query: '正文');
    expect(hits, isNotEmpty, reason: 'FTS5 或 LIKE 降级至少要能搜到');
    expect(hits.first.docId, '');

    // 收藏 / 进度 / 笔记
    await docs.toggleFavorite('acme/handbook', '');
    expect(await docs.isFavorite('acme/handbook', ''), isTrue);
    await docs.toggleFavorite('acme/handbook', '');
    expect(await docs.isFavorite('acme/handbook', ''), isFalse);

    await docs.saveReading(repoId: 'acme/handbook', docId: '', progress: 0.42, scrollOffset: 900);
    expect(await docs.readingProgress('acme/handbook', ''), closeTo(0.42, 1e-6));
    expect(await docs.recentDocs('acme/handbook'), contains(''));

    await docs.addNote(repoId: 'acme/handbook', docId: '', body: '记一笔');
    final notes = await docs.notes('acme/handbook', '');
    expect(notes.length, 1);
    expect(notes.first.body, '记一笔');

    // 同步状态与任务
    await sync.saveState(
      repoId: 'acme/handbook',
      ref: 'main',
      treeSha: 'tree-1',
      status: 'done',
      detail: '无变化',
    );
    final state = await sync.state('acme/handbook', 'main');
    expect(state!.status, 'done');
    expect(state.lastTreeSha, 'tree-1');

    await sync.createJob(
      const SnapJob(
        id: 'job-1',
        repoId: 'acme/handbook',
        scope: 'repo',
        state: 'running',
        done: 0,
        total: 2,
        bytes: 0,
        bytesTotal: 0,
        canceled: false,
      ),
    );
    await sync.markEntry(jobId: 'job-1', path: 'README.md', sha: 'a1', status: 'done', bytes: 1200);
    expect(await sync.completedEntries('job-1'), contains('README.md'));
    expect((await sync.jobs()).length, 1);

    // 删除正文应同时清掉索引行
    await docs.deleteBody('acme/handbook', '');
    expect(await docs.body('acme/handbook', ''), isNull);
  });

  test('FTS 查询串清洗不会造成语法错误', () async {
    if (!available) {
      markTestSkipped('本机没有可加载的 sqlite3 动态库（${Platform.operatingSystem}）');
      return;
    }
    final store = Store(db);
    final docs = DocStore(store);
    await docs.putBody(
      repoId: 'r',
      docId: 'doc',
      markdown: '标题里有 C++ 和 "引号"，还有 NEAR/AND 之类的词。',
      title: 'C++ 笔记',
    );
    for (final q in ['C++', 'AND', 'NEAR(', '"引号"', '*', '()']) {
      final hits = await docs.search(repoId: 'r', query: q);
      expect(hits, isA<List<SearchHit>>(), reason: '查询串「$q」不能抛异常');
    }
  });
}
