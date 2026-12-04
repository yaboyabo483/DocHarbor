import 'package:drift/drift.dart';

import '../io/logging.dart';
import 'db.dart';

class CachedBody {
  const CachedBody({required this.markdown, required this.sha, required this.cachedAt, required this.fromCache});

  final String markdown;
  final String sha;
  final DateTime cachedAt;
  final bool fromCache;
}

class SearchHit {
  const SearchHit({required this.docId, required this.title, required this.snippet});

  final String docId;
  final String title;
  final String snippet;
}

class DocStore {
  DocStore(this._store);

  final Store _store;

  Future<CachedBody?> body(String repoId, String docId) async {
    final rows = await _store.q(
      'SELECT markdown, sha, cached_at, from_cache FROM doc_bodies WHERE repo_id = ? AND doc_id = ? LIMIT 1',
      [Variable<String>(repoId), Variable<String>(docId)],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final md = str(r['markdown']);
    if (md == null) return null;
    return CachedBody(
      markdown: md,
      sha: str(r['sha']) ?? '',
      cachedAt: DateTime.fromMillisecondsSinceEpoch(intOr(r['cached_at'])),
      fromCache: intOr(r['from_cache']) == 1,
    );
  }

  Future<void> putBody({
    required String repoId,
    required String docId,
    required String markdown,
    String sha = '',
    bool fromCache = false,
    String title = '',
  }) async {
    await _store.x(
      'INSERT INTO doc_bodies(doc_id, repo_id, sha, markdown, bytes, from_cache, cached_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(repo_id, doc_id) DO UPDATE SET sha=excluded.sha, markdown=excluded.markdown, '
      'bytes=excluded.bytes, from_cache=excluded.from_cache, cached_at=excluded.cached_at',
      [
        Variable<String>(docId),
        Variable<String>(repoId),
        Variable<String>(sha),
        Variable<String>(markdown),
        Variable<int>(markdown.length),
        Variable<int>(fromCache ? 1 : 0),
        Variable<int>(nowMs()),
      ],
    );
    await index(repoId: repoId, docId: docId, title: title, body: markdown);
  }

  Future<void> index({required String repoId, required String docId, required String title, required String body}) async {
    if (!_store.ftsReady) return;
    await _store.x(
      'DELETE FROM docs_fts WHERE doc_id = ? AND repo_id = ?',
      [Variable<String>(docId), Variable<String>(repoId)],
    );
    await _store.x(
      'INSERT INTO docs_fts(doc_id, repo_id, title, body) VALUES (?, ?, ?, ?)',
      [Variable<String>(docId), Variable<String>(repoId), Variable<String>(title), Variable<String>(body)],
    );
  }

  /// FTS5 查询串必须清洗：用户输入里的 " * : ( ) 都是语法字符。
  static String sanitizeFtsQuery(String raw) {
    final tokens = raw
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'["*:()^\-+]'), ' ').trim())
        .where((t) => t.isNotEmpty)
        .take(8)
        .map((t) => '"${t.replaceAll('"', '')}"')
        .toList();
    return tokens.join(' OR ');
  }

  Future<List<SearchHit>> search({
    required String repoId,
    required String query,
    int limit = 50,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    if (_store.ftsReady) {
      final fts = sanitizeFtsQuery(trimmed);
      if (fts.isNotEmpty) {
        final rows = await _store.q(
          'SELECT doc_id, title, snippet(docs_fts, 3, ?, ?, ?, 24) AS snip FROM docs_fts '
          'WHERE repo_id = ? AND docs_fts MATCH ? ORDER BY rank LIMIT ?',
          [
            Variable<String>('«'),
            Variable<String>('»'),
            Variable<String>('…'),
            Variable<String>(repoId),
            Variable<String>(fts),
            Variable<int>(limit),
          ],
        );
        if (rows.isNotEmpty) {
          return rows
              .map(
                (r) => SearchHit(
                  docId: str(r['doc_id']) ?? '',
                  title: str(r['title']) ?? '',
                  snippet: str(r['snip']) ?? '',
                ),
              )
              .toList();
        }
      }
    }
    // 降级：LIKE 扫描。标题命中排前面，避免正文命中淹没标题。
    final like = '%$trimmed%';
    final rows = await _store.q(
      'SELECT b.doc_id AS doc_id, d.title AS title, b.markdown AS body FROM doc_bodies b '
      'LEFT JOIN docs d ON d.id = b.doc_id AND d.repo_id = b.repo_id '
      'WHERE b.repo_id = ? AND (b.markdown LIKE ? OR d.title LIKE ?) LIMIT ?',
      [
        Variable<String>(repoId),
        Variable<String>(like),
        Variable<String>(like),
        Variable<int>(limit),
      ],
    );
    return _toHits(rows, trimmed);
  }

  List<SearchHit> _toHits(List<Map<String, Object?>> rows, String needle) {
    final hits = <SearchHit>[];
    for (final r in rows) {
      final body = str(r['body']) ?? '';
      final title = str(r['title']) ?? '';
      hits.add(SearchHit(docId: str(r['doc_id']) ?? '', title: title, snippet: _snippet(body, needle)));
    }
    hits.sort((a, b) {
      final at = a.title.toLowerCase().contains(needle.toLowerCase());
      final bt = b.title.toLowerCase().contains(needle.toLowerCase());
      if (at != bt) return at ? -1 : 1;
      return a.docId.compareTo(b.docId);
    });
    return hits;
  }

  static String _snippet(String body, String needle, {int radius = 28}) {
    final i = body.toLowerCase().indexOf(needle.toLowerCase());
    if (i < 0) return body.length > radius * 2 ? '${body.substring(0, radius * 2)}…' : body;
    final start = (i - radius).clamp(0, body.length);
    final end = (i + needle.length + radius).clamp(0, body.length);
    return '${start > 0 ? '…' : ''}${body.substring(start, end)}${end < body.length ? '…' : ''}';
  }

  Future<double> readingProgress(String repoId, String docId) async {
    final rows = await _store.q(
      'SELECT progress FROM reading_state WHERE repo_id = ? AND doc_id = ? LIMIT 1',
      [Variable<String>(repoId), Variable<String>(docId)],
    );
    return rows.isEmpty ? 0 : dblOr(rows.first['progress']);
  }

  Future<void> saveReading({
    required String repoId,
    required String docId,
    required double progress,
    required double scrollOffset,
  }) async {
    await _store.x(
      'INSERT INTO reading_state(repo_id, doc_id, progress, scroll_offset, updated_at) VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(repo_id, doc_id) DO UPDATE SET progress=excluded.progress, '
      'scroll_offset=excluded.scroll_offset, updated_at=excluded.updated_at',
      [
        Variable<String>(repoId),
        Variable<String>(docId),
        Variable<double>(progress.clamp(0, 1)),
        Variable<double>(scrollOffset),
        Variable<int>(nowMs()),
      ],
    );
  }

  Future<List<String>> recentDocs(String repoId, {int limit = 12}) async {
    final rows = await _store.q(
      'SELECT doc_id FROM reading_state WHERE repo_id = ? ORDER BY updated_at DESC LIMIT ?',
      [Variable<String>(repoId), Variable<int>(limit)],
    );
    // 根 README 的 doc_id 就是空串，不能当脏数据过滤掉
    return rows.map((r) => str(r['doc_id'])).whereType<String>().toList();
  }

  Future<bool> isFavorite(String repoId, String docId) async {
    final rows = await _store.q(
      'SELECT 1 AS ok FROM favorites WHERE repo_id = ? AND doc_id = ? LIMIT 1',
      [Variable<String>(repoId), Variable<String>(docId)],
    );
    return rows.isNotEmpty;
  }

  Future<void> toggleFavorite(String repoId, String docId) async {
    if (await isFavorite(repoId, docId)) {
      await _store.x(
        'DELETE FROM favorites WHERE repo_id = ? AND doc_id = ?',
        [Variable<String>(repoId), Variable<String>(docId)],
      );
    } else {
      await _store.x(
        'INSERT OR REPLACE INTO favorites(repo_id, doc_id, created_at) VALUES (?, ?, ?)',
        [Variable<String>(repoId), Variable<String>(docId), Variable<int>(nowMs())],
      );
    }
  }

  Future<List<String>> favorites(String repoId) async {
    final rows = await _store.q(
      'SELECT doc_id FROM favorites WHERE repo_id = ? ORDER BY created_at DESC',
      [Variable<String>(repoId)],
    );
    return rows.map((r) => str(r['doc_id'])).whereType<String>().toList();
  }

  Future<List<({int id, String body, DateTime updatedAt})>> notes(String repoId, String docId) async {
    final rows = await _store.q(
      'SELECT id, body, updated_at FROM notes WHERE repo_id = ? AND doc_id = ? ORDER BY updated_at DESC',
      [Variable<String>(repoId), Variable<String>(docId)],
    );
    return rows
        .map(
          (r) => (
            id: intOr(r['id']),
            body: str(r['body']) ?? '',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(intOr(r['updated_at'])),
          ),
        )
        .toList();
  }

  Future<void> addNote({required String repoId, required String docId, required String body}) async {
    if (body.trim().isEmpty) return;
    await _store.x(
      'INSERT INTO notes(repo_id, doc_id, body, created_at, updated_at) VALUES (?, ?, ?, ?, ?)',
      [
        Variable<String>(repoId),
        Variable<String>(docId),
        Variable<String>(body.trim()),
        Variable<int>(nowMs()),
        Variable<int>(nowMs()),
      ],
    );
  }

  Future<void> deleteNote(int id) async {
    await _store.x('DELETE FROM notes WHERE id = ?', [Variable<int>(id)]);
  }

  Future<int> cachedBodyCount(String repoId) async {
    final rows = await _store.q(
      'SELECT COUNT(*) AS c FROM doc_bodies WHERE repo_id = ?',
      [Variable<String>(repoId)],
    );
    if (rows.isEmpty) return 0;
    Log.d('doc', 'cached body count for $repoId');
    return intOr(rows.first['c']);
  }

  /// 构图要扫全部已缓存正文；一次取回，避免 N 次查询。
  Future<Map<String, String>> allBodies(String repoId) async {
    final rows = await _store.q(
      'SELECT doc_id, markdown FROM doc_bodies WHERE repo_id = ?',
      [Variable<String>(repoId)],
    );
    final out = <String, String>{};
    for (final r in rows) {
      final id = str(r['doc_id']);
      final md = str(r['markdown']);
      if (id != null && md != null) out[id] = md;
    }
    return out;
  }

  Future<void> updateTitle(String repoId, String docId, String title) async {
    await _store.x(
      'UPDATE docs SET title = ? WHERE repo_id = ? AND id = ?',
      [Variable<String>(title), Variable<String>(repoId), Variable<String>(docId)],
    );
  }

  Future<void> deleteBody(String repoId, String docId) async {
    await _store.x(
      'DELETE FROM doc_bodies WHERE repo_id = ? AND doc_id = ?',
      [Variable<String>(repoId), Variable<String>(docId)],
    );
    await _store.x(
      'DELETE FROM docs_fts WHERE repo_id = ? AND doc_id = ?',
      [Variable<String>(repoId), Variable<String>(docId)],
    );
  }

  Future<int> cacheBytes(String repoId) async {
    final rows = await _store.q(
      'SELECT COALESCE(SUM(bytes), 0) AS total FROM doc_bodies WHERE repo_id = ?',
      [Variable<String>(repoId)],
    );
    return rows.isEmpty ? 0 : intOr(rows.first['total']);
  }
}
