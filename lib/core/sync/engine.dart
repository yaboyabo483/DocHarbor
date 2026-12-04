import 'dart:async';

import '../../domain/models/repo_ref.dart';
import '../../domain/models/tree_snapshot.dart';
import '../io/logging.dart';
import '../io/media_cache.dart';
import '../net/urls.dart';
import '../parse/doc_discovery.dart';
import '../store/doc_store.dart';
import '../store/index_store.dart';
import '../store/sync_store.dart';
import '../source/chain.dart';

class SyncProgress {
  const SyncProgress({
    required this.done,
    required this.total,
    required this.bytes,
    this.label = '',
  });

  final int done;
  final int total;
  final int bytes;
  final String label;

  double get ratio => total <= 0 ? 0 : (done / total).clamp(0, 1);
}

class SyncReport {
  const SyncReport({
    this.updated = 0,
    this.removed = 0,
    this.failed = 0,
    this.bytes = 0,
    this.canceled = false,
    this.tree,
  });

  final int updated;
  final int removed;
  final int failed;
  final int bytes;
  final bool canceled;
  final TreeSnapshot? tree;

  bool get touched => updated > 0 || removed > 0;
}

class SyncEngine {
  SyncEngine({
    required this.chain,
    required this.docs,
    required this.indexStore,
    required this.syncStore,
    required this.media,
    required this.repoId,
    required this.repo,
  });

  final SourceChain chain;
  final DocStore docs;
  final IndexStore indexStore;
  final SyncStore syncStore;
  final MediaCache media;

  String repoId;
  RepoRef repo;
  String ref = '';

  bool _running = false;
  bool get running => _running;

  /// 增量同步：只拉 sha 变了的文件（§5.5）。返回变化数，供 Snackbar 文案。
  Future<SyncReport> incremental({
    required TreeSnapshot latest,
    TreeSnapshot? previous,
    bool Function()? canceled,
    void Function(SyncProgress)? onProgress,
  }) async {
    if (_running) return const SyncReport();
    _running = true;
    final jobId = 'sync-${DateTime.now().millisecondsSinceEpoch}';
    var updated = 0;
    var removed = 0;
    var failed = 0;
    var bytes = 0;

    try {
      final prevByPath = {for (final e in (previous?.entries ?? const <TreeEntry>[])) e.path: e.sha};
      final changed = <TreeEntry>[];
      for (final e in latest.entries) {
        if (!e.isMarkdown) continue;
        final prevSha = prevByPath[e.path];
        if (prevSha == null || prevSha != e.sha || prevSha.isEmpty) changed.add(e);
      }
      final latestPaths = latest.entries.map((e) => e.path).toSet();
      final removedPaths = prevByPath.keys.where((p) => !latestPaths.contains(p)).toList();

      final total = changed.length + removedPaths.length;
      await syncStore.createJob(
        SnapJob(
          id: jobId,
          repoId: repoId,
          scope: 'incremental',
          state: 'running',
          done: 0,
          total: total,
          bytes: 0,
          bytesTotal: 0,
          canceled: false,
        ),
      );
      onProgress?.call(SyncProgress(done: 0, total: total, bytes: 0, label: '比对完成'));

      var done = 0;
      for (final entry in changed) {
        if (canceled?.call() == true) {
          await syncStore.cancelJob(jobId);
          return SyncReport(updated: updated, removed: removed, failed: failed, bytes: bytes, canceled: true);
        }
        final docId = _docIdForPath(entry.path, latest);
        final doc = await chain.loadDoc(repoId: repoId, path: entry.path, ref: latest.ref);
        if (doc == null) {
          failed++;
          await syncStore.markEntry(jobId: jobId, path: entry.path, sha: entry.sha, status: 'failed');
        } else {
          await docs.putBody(
            repoId: repoId,
            docId: docId,
            markdown: doc.markdown,
            sha: entry.sha,
            fromCache: true,
            title: titleFromMarkdown(doc.markdown) ?? '',
          );
          updated++;
          bytes += doc.markdown.length;
          await syncStore.markEntry(
            jobId: jobId,
            path: entry.path,
            sha: entry.sha,
            status: 'done',
            bytes: doc.markdown.length,
          );
        }
        done++;
        onProgress?.call(SyncProgress(done: done, total: total, bytes: bytes, label: entry.name));
        if (done % 5 == 0) await syncStore.updateJobProgress(jobId, done: done, bytes: bytes);
      }

      if (removedPaths.isNotEmpty) {
        for (final path in removedPaths) {
          await docs.deleteBody(repoId, _docIdForPath(path, latest));
          removed++;
        }
      }

      await syncStore.finishJob(jobId, state: 'done');
      await syncStore.saveState(
        repoId: repoId,
        ref: latest.ref,
        treeSha: latest.treeSha,
        status: 'done',
        detail: '增量 $updated 篇',
      );
      Log.i('sync', '增量同步完成：更新 $updated，删除 $removed，失败 $failed');
      return SyncReport(updated: updated, removed: removed, failed: failed, bytes: bytes, tree: latest);
    } catch (e, st) {
      Log.e('sync', '增量同步失败', e, st);
      await syncStore.finishJob(jobId, state: 'failed', error: '$e');
      return SyncReport(updated: updated, removed: removed, failed: failed, bytes: bytes);
    } finally {
      _running = false;
    }
  }

  /// 离线快照（§5.5）：只当前文档 / 当前目录 / 全仓库，带体积预估与断点续传。
  Future<SyncReport> snapshot({
    required TreeSnapshot tree,
    required Set<String> docIds,
    bool withAttachments = true,
    bool Function()? canceled,
    void Function(SyncProgress)? onProgress,
  }) async {
    if (_running) return const SyncReport();
    _running = true;
    var updated = 0;
    var failed = 0;
    var bytes = 0;

    try {
      final targets = tree.entries.where((e) => e.isMarkdown).where((e) {
        final id = _docIdForPath(e.path, tree);
        return docIds.contains(id);
      }).toList();

      final attachments = withAttachments
          ? tree.entries.where((e) => e.isImage).where((e) {
              final dir = e.dir;
              return docIds.contains(dir) || docIds.contains(e.path);
            }).toList()
          : const <TreeEntry>[];

      final total = targets.length + attachments.length;
      final jobId = 'snap-${DateTime.now().millisecondsSinceEpoch}';

      // 断点续传：已完成的不再重复下载
      final doneBefore = await syncStore.completedEntries(jobId);
      var done = doneBefore.length;

      onProgress?.call(SyncProgress(done: done, total: total, bytes: bytes, label: '开始保存'));
      await syncStore.createJob(
        SnapJob(
          id: jobId,
          repoId: repoId,
          scope: 'snapshot',
          state: 'running',
          done: done,
          total: total,
          bytes: 0,
          bytesTotal: 0,
          canceled: false,
        ),
      );

      for (final entry in targets) {
        if (canceled?.call() == true) {
          await syncStore.cancelJob(jobId);
          return SyncReport(updated: updated, failed: failed, bytes: bytes, canceled: true);
        }
        if (doneBefore.contains(entry.path)) continue;
        final doc = await chain.loadDoc(repoId: repoId, path: entry.path, ref: tree.ref);
        if (doc == null) {
          failed++;
        } else {
          final docId = _docIdForPath(entry.path, tree);
          await docs.putBody(
            repoId: repoId,
            docId: docId,
            markdown: doc.markdown,
            sha: entry.sha,
            fromCache: true,
            title: titleFromMarkdown(doc.markdown) ?? '',
          );
          updated++;
          bytes += doc.markdown.length;
          await syncStore.markEntry(
            jobId: jobId,
            path: entry.path,
            sha: entry.sha,
            status: 'done',
            bytes: doc.markdown.length,
          );
        }
        done++;
        onProgress?.call(SyncProgress(done: done, total: total, bytes: bytes, label: entry.name));
      }

      for (final entry in attachments) {
        if (canceled?.call() == true) {
          await syncStore.cancelJob(jobId);
          return SyncReport(updated: updated, failed: failed, bytes: bytes, canceled: true);
        }
        final url = Urls.raw(repo, tree.ref, entry.path);
        final data = await media.bytes(url);
        if (data == null) {
          failed++;
        } else {
          bytes += data.length;
          await syncStore.markEntry(
            jobId: jobId,
            path: entry.path,
            sha: entry.sha,
            status: 'done',
            bytes: data.length,
          );
        }
        done++;
        onProgress?.call(SyncProgress(done: done, total: total, bytes: bytes, label: entry.name));
      }

      await syncStore.finishJob(jobId, state: 'done');
      await syncStore.saveState(
        repoId: repoId,
        ref: tree.ref,
        treeSha: tree.treeSha,
        status: 'done',
        detail: '快照 $updated 篇',
      );
      return SyncReport(updated: updated, failed: failed, bytes: bytes);
    } catch (e, st) {
      Log.e('sync', '快照失败', e, st);
      return SyncReport(updated: updated, failed: failed, bytes: bytes);
    } finally {
      _running = false;
    }
  }

  /// 路径 → docId：与 discoverDocs 保持同一套规则（README 所在目录，根目录空串）。
  String _docIdForPath(String path, TreeSnapshot tree) {
    final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
    final isReadme = name == 'readme.md' || name == 'readme.markdown' || name == 'readme';
    if (isReadme) {
      final i = path.lastIndexOf('/');
      return i < 0 ? '' : path.substring(0, i);
    }
    return path;
  }
}
