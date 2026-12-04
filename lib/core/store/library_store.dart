import 'package:drift/drift.dart';

import 'db.dart';

/// 一个"离线资料库"的摘要：切换仓库不会删数据，这里就是那份数据的索引。
class LibraryInfo {
  const LibraryInfo({
    required this.id,
    required this.owner,
    required this.name,
    required this.url,
    required this.ref,
    required this.docs,
    required this.bodies,
    required this.bodyBytes,
    required this.attachments,
    required this.attachmentBytes,
    required this.updatedAt,
  });

  final String id;
  final String owner;
  final String name;
  final String url;
  final String ref;
  final int docs;
  final int bodies;
  final int bodyBytes;
  final int attachments;
  final int attachmentBytes;
  final int updatedAt;

  String get displayName => owner.isEmpty || name.isEmpty ? id : '$owner/$name';

  int get totalBytes => bodyBytes + attachmentBytes;

  /// 正文数量够不够判断"整库离线"：文档数 = 已缓存正文数即视为完整。
  bool get fullyCached => docs > 0 && bodies >= docs;

  String get sizeLabel => formatBytes(totalBytes);

  DateTime get updatedAtDate => DateTime.fromMillisecondsSinceEpoch(updatedAt);

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}

/// 资料库管理：列出本机已有离线数据的仓库、导出、删除。
///
/// 所有表都以 repo_id 为主键前缀，所以"切换资料库"天然不会碰别的仓库的数据；
/// 这个类只负责把这些分散的表聚合成一份可展示的清单。
class LibraryStore {
  LibraryStore(this._store);

  final Store _store;

  Future<List<LibraryInfo>> list() async {
    final rows = await _store.q('''
      WITH ids AS (
        SELECT id AS repo_id FROM repos
        UNION SELECT repo_id FROM doc_bodies
        UNION SELECT repo_id FROM docs
      )
      SELECT
        i.repo_id AS id,
        COALESCE(r.owner, '') AS owner,
        COALESCE(r.name, '') AS name,
        COALESCE(r.url, '') AS url,
        COALESCE(r.ref, '') AS ref,
        COALESCE(r.updated_at, 0) AS updated_at,
        (SELECT COUNT(*) FROM docs d WHERE d.repo_id = i.repo_id) AS docs,
        (SELECT COUNT(*) FROM doc_bodies b WHERE b.repo_id = i.repo_id) AS bodies,
        (SELECT COALESCE(SUM(b.bytes), 0) FROM doc_bodies b WHERE b.repo_id = i.repo_id) AS body_bytes,
        (SELECT COUNT(*) FROM attachments a WHERE a.repo_id = i.repo_id AND a.missing = 0) AS attachments,
        (SELECT COALESCE(SUM(a.bytes), 0) FROM attachments a WHERE a.repo_id = i.repo_id AND a.missing = 0) AS att_bytes
      FROM ids i
      LEFT JOIN repos r ON r.id = i.repo_id
      ORDER BY updated_at DESC, id ASC
    ''');

    return rows
        .map((r) => LibraryInfo(
              id: str(r['id']) ?? '',
              owner: str(r['owner']) ?? '',
              name: str(r['name']) ?? '',
              url: str(r['url']) ?? '',
              ref: str(r['ref']) ?? '',
              docs: intOr(r['docs']),
              bodies: intOr(r['bodies']),
              bodyBytes: intOr(r['body_bytes']),
              attachments: intOr(r['attachments']),
              attachmentBytes: intOr(r['att_bytes']),
              updatedAt: intOr(r['updated_at']),
            ))
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);
  }

  /// 导出用：全部正文（docId → markdown）。
  Future<Map<String, String>> bodies(String repoId) async {
    final rows = await _store.q(
      'SELECT doc_id, markdown FROM doc_bodies WHERE repo_id = ?',
      [Variable<String>(repoId)],
    );
    return {
      for (final r in rows) str(r['doc_id']) ?? '': str(r['markdown']) ?? '',
    };
  }

  Future<List<Map<String, Object?>>> docs(String repoId) => _store.q(
        'SELECT id, path, title, dir, bytes FROM docs WHERE repo_id = ? ORDER BY path',
        [Variable<String>(repoId)],
      );

  Future<List<Map<String, Object?>>> attachments(String repoId) => _store.q(
        'SELECT path, url, sha, bytes, missing FROM attachments WHERE repo_id = ? ORDER BY path',
        [Variable<String>(repoId)],
      );

  /// 彻底删掉一个库的全部本地数据（不含磁盘上的临时导出文件）。
  Future<void> purge(String repoId) async {
    const tables = [
      'doc_bodies',
      'docs_fts',
      'edges',
      'docs',
      'attachments',
      'reading_state',
      'favorites',
      'notes',
      'snap_jobs',
      'tree_snapshots',
      'sync_state',
    ];
    for (final t in tables) {
      await _store.x('DELETE FROM $t WHERE repo_id = ?', [Variable<String>(repoId)]);
    }
    // repos 的主键叫 id，不是 repo_id
    await _store.x('DELETE FROM repos WHERE id = ?', [Variable<String>(repoId)]);
  }
}
