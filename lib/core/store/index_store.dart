import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/models/nav_graph.dart';
import '../../domain/models/quality.dart';
import '../../domain/models/tree_snapshot.dart';
import '../io/logging.dart';
import 'db.dart';

/// 文件树 + 文档节点 + 边 + 附件 的持久化。整棵树按 repo+ref 存 JSON 快照为主，
/// 结构化表供搜索/收藏/进度复用同一 repo_id。
class IndexStore {
  IndexStore(this._store);

  final Store _store;

  Future<void> saveTree(String repoId, TreeSnapshot snapshot) async {
    final payload = jsonEncode(snapshot.toJson());
    await _store.x(
      'INSERT INTO tree_snapshots(repo_id, ref, payload, entry_count, source, complete, fetched_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(repo_id, ref) DO UPDATE SET payload=excluded.payload, entry_count=excluded.entry_count, '
      'source=excluded.source, complete=excluded.complete, fetched_at=excluded.fetched_at',
      [
        Variable<String>(repoId),
        Variable<String>(snapshot.ref),
        Variable<String>(payload),
        Variable<int>(snapshot.entries.length),
        Variable<String>(snapshot.source),
        Variable<int>(snapshot.complete ? 1 : 0),
        Variable<int>(snapshot.fetchedAt.millisecondsSinceEpoch),
      ],
    );
  }

  Future<TreeSnapshot?> loadTree(String repoId, {String? ref}) async {
    final rows = ref == null
        ? await _store.q(
            'SELECT payload FROM tree_snapshots WHERE repo_id = ? ORDER BY fetched_at DESC LIMIT 1',
            [Variable<String>(repoId)],
          )
        : await _store.q(
            'SELECT payload FROM tree_snapshots WHERE repo_id = ? AND ref = ? LIMIT 1',
            [Variable<String>(repoId), Variable<String>(ref)],
          );
    if (rows.isEmpty) return null;
    final raw = rows.first['payload'];
    if (raw is! String) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return TreeSnapshot.fromJson(decoded.cast<String, dynamic>());
    } catch (e) {
      Log.w('index', '树快照损坏，忽略：$e');
      return null;
    }
  }

  Future<bool> hasTree(String repoId) async {
    final rows = await _store.q(
      'SELECT 1 AS ok FROM tree_snapshots WHERE repo_id = ? LIMIT 1',
      [Variable<String>(repoId)],
    );
    return rows.isNotEmpty;
  }

  /// 全量替换某仓库的节点/边/附件；树变了就整体重写，避免脏行。
  Future<void> saveIndex({
    required String repoId,
    required Map<String, DocNode> nodes,
    required List<DocEdge> edges,
    required Map<String, List<Attachment>> attachments,
  }) async {
    await _store.tx<void>(() async {
      await _store.x('DELETE FROM docs WHERE repo_id = ?', [Variable<String>(repoId)]);
      await _store.x('DELETE FROM edges WHERE repo_id = ?', [Variable<String>(repoId)]);
      await _store.x('DELETE FROM attachments WHERE repo_id = ?', [Variable<String>(repoId)]);
      for (final node in nodes.values) {
        await _store.x(
          'INSERT OR REPLACE INTO docs(id, repo_id, path, title, dir, sha, bytes, quality, quality_score, fetched_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            Variable<String>(node.id),
            Variable<String>(repoId),
            Variable<String>(node.path),
            Variable<String>(node.title),
            Variable<String>(node.dir),
            Variable<String>(node.sha),
            Variable<int>(node.bytes),
            Variable<String>(node.quality.name),
            Variable<double>(node.qualityScore),
            Variable<int>(nowMs()),
          ],
        );
      }
      for (final e in edges) {
        await _store.x(
          'INSERT OR REPLACE INTO edges(repo_id, from_id, to_id, anchor, text, kind, raw) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            Variable<String>(repoId),
            Variable<String>(e.from),
            Variable<String>(e.to),
            Variable<String>(e.anchor ?? ''),
            Variable<String>(e.text),
            Variable<String>(e.kind.name),
            Variable<String>(e.raw ?? ''),
          ],
        );
      }
      for (final entry in attachments.entries) {
        for (final a in entry.value) {
          await _store.x(
            'INSERT OR REPLACE INTO attachments(repo_id, path, sha, url, local_path, bytes, missing) '
            'VALUES (?, ?, ?, ?, ?, ?, ?)',
            [
              Variable<String>(repoId),
              Variable<String>(a.path),
              Variable<String>(a.sha),
              Variable<String>(a.path),
              Variable<String>(a.localPath ?? ''),
              Variable<int>(a.bytes),
              Variable<int>(a.missing ? 1 : 0),
            ],
          );
        }
      }
    });
  }

  Future<({Map<String, DocNode> nodes, List<DocEdge> edges})> loadIndex(String repoId) async {
    final docRows = await _store.q(
      'SELECT * FROM docs WHERE repo_id = ?',
      [Variable<String>(repoId)],
    );
    final edgeRows = await _store.q(
      'SELECT * FROM edges WHERE repo_id = ?',
      [Variable<String>(repoId)],
    );
    final nodes = <String, DocNode>{};
    for (final r in docRows) {
      final id = str(r['id']) ?? '';
      final quality = Quality.values.firstWhere(
        (q) => q.name == str(r['quality']),
        orElse: () => Quality.ok,
      );
      nodes[id] = DocNode(
        id: id,
        path: str(r['path']) ?? id,
        title: str(r['title']) ?? id,
        dir: str(r['dir']) ?? '',
        sha: str(r['sha']) ?? '',
        bytes: intOr(r['bytes']),
        quality: quality,
        qualityScore: dblOr(r['quality_score'], 1),
      );
    }
    final edges = <DocEdge>[];
    for (final r in edgeRows) {
      edges.add(
        DocEdge(
          from: str(r['from_id']) ?? '',
          to: str(r['to_id']) ?? '',
          anchor: (str(r['anchor']) ?? '').isEmpty ? null : str(r['anchor']),
          text: str(r['text']) ?? '',
          kind: EdgeKind.values.firstWhere(
            (k) => k.name == str(r['kind']),
            orElse: () => EdgeKind.rel,
          ),
          raw: (str(r['raw']) ?? '').isEmpty ? null : str(r['raw']),
        ),
      );
    }
    return (nodes: nodes, edges: edges);
  }

  Future<void> upsertRepo({
    required String id,
    required String owner,
    required String name,
    required String url,
    required String ref,
    required String treeSha,
    String? sourceLabel,
  }) async {
    await _store.x(
      'INSERT INTO repos(id, owner, name, url, ref, tree_sha, source_label, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET ref=excluded.ref, tree_sha=excluded.tree_sha, '
      'source_label=excluded.source_label, updated_at=excluded.updated_at',
      [
        Variable<String>(id),
        Variable<String>(owner),
        Variable<String>(name),
        Variable<String>(url),
        Variable<String>(ref),
        Variable<String>(treeSha),
        Variable<String>(sourceLabel ?? ''),
        Variable<int>(nowMs()),
      ],
    );
  }

  Future<String?> repoTreeSha(String repoId) async {
    final rows = await _store.q(
      'SELECT tree_sha FROM repos WHERE id = ? LIMIT 1',
      [Variable<String>(repoId)],
    );
    if (rows.isEmpty) return null;
    return str(rows.first['tree_sha']);
  }
}
