import 'dart:convert';

import 'package:drift/drift.dart';

import 'db.dart';

class SyncStateRow {
  const SyncStateRow({
    required this.lastTreeSha,
    required this.lastSyncAt,
    required this.status,
    this.detail,
  });

  final String lastTreeSha;
  final DateTime? lastSyncAt;

  /// idle / running / done / failed
  final String status;
  final String? detail;
}

class SnapJob {
  const SnapJob({
    required this.id,
    required this.repoId,
    required this.scope,
    required this.state,
    required this.done,
    required this.total,
    required this.bytes,
    required this.bytesTotal,
    required this.canceled,
    this.error,
    this.target,
  });

  final String id;
  final String repoId;
  final String scope;
  final String state;
  final int done;
  final int total;
  final int bytes;
  final int bytesTotal;
  final bool canceled;
  final String? error;
  final String? target;

  double get progress {
    if (total <= 0) return 0;
    return (done / total).clamp(0, 1);
  }

  bool get running => state == 'running';
}

class SyncStore {
  SyncStore(this._store);

  final Store _store;

  Future<SyncStateRow?> state(String repoId, String ref) async {
    final rows = await _store.q(
      'SELECT * FROM sync_state WHERE repo_id = ? AND ref = ? LIMIT 1',
      [Variable<String>(repoId), Variable<String>(ref)],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final ms = intOr(r['last_sync_at']);
    return SyncStateRow(
      lastTreeSha: str(r['last_tree_sha']) ?? '',
      lastSyncAt: ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms),
      status: str(r['status']) ?? 'idle',
      detail: str(r['detail']),
    );
  }

  Future<void> saveState({
    required String repoId,
    required String ref,
    required String treeSha,
    required String status,
    String? detail,
  }) async {
    await _store.x(
      'INSERT INTO sync_state(repo_id, ref, last_tree_sha, last_sync_at, status, detail) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(repo_id, ref) DO UPDATE SET last_tree_sha=excluded.last_tree_sha, '
      'last_sync_at=excluded.last_sync_at, status=excluded.status, detail=excluded.detail',
      [
        Variable<String>(repoId),
        Variable<String>(ref),
        Variable<String>(treeSha),
        Variable<int>(status == 'done' ? nowMs() : 0),
        Variable<String>(status),
        Variable<String>(detail ?? ''),
      ],
    );
  }

  Future<void> createJob(SnapJob job) async {
    await _store.x(
      'INSERT OR REPLACE INTO snap_jobs(id, repo_id, scope, target, state, done, total, bytes, bytes_total, canceled, error, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        Variable<String>(job.id),
        Variable<String>(job.repoId),
        Variable<String>(job.scope),
        Variable<String>(job.target ?? ''),
        Variable<String>(job.state),
        Variable<int>(job.done),
        Variable<int>(job.total),
        Variable<int>(job.bytes),
        Variable<int>(job.bytesTotal),
        Variable<int>(job.canceled ? 1 : 0),
        Variable<String>(job.error ?? ''),
        Variable<int>(nowMs()),
      ],
    );
  }

  Future<void> updateJobProgress(String id, {required int done, required int bytes, int? total}) async {
    if (total == null) {
      await _store.x(
        'UPDATE snap_jobs SET done = ?, bytes = ? WHERE id = ?',
        [Variable<int>(done), Variable<int>(bytes), Variable<String>(id)],
      );
    } else {
      await _store.x(
        'UPDATE snap_jobs SET done = ?, bytes = ?, total = ? WHERE id = ?',
        [Variable<int>(done), Variable<int>(bytes), Variable<int>(total), Variable<String>(id)],
      );
    }
  }

  Future<void> finishJob(String id, {required String state, String? error}) async {
    await _store.x(
      'UPDATE snap_jobs SET state = ?, error = ? WHERE id = ?',
      [Variable<String>(state), Variable<String>(error ?? ''), Variable<String>(id)],
    );
  }

  Future<void> cancelJob(String id) async {
    await _store.x(
      'UPDATE snap_jobs SET canceled = 1, state = ? WHERE id = ?',
      [Variable<String>('canceled'), Variable<String>(id)],
    );
  }

  Future<List<SnapJob>> jobs({String? repoId, bool onlyRunning = false}) async {
    final rows = repoId == null
        ? await _store.q(
            onlyRunning
                ? "SELECT * FROM snap_jobs WHERE state = 'running' ORDER BY created_at DESC"
                : 'SELECT * FROM snap_jobs ORDER BY created_at DESC LIMIT 50',
          )
        : await _store.q(
            onlyRunning
                ? "SELECT * FROM snap_jobs WHERE repo_id = ? AND state = 'running' ORDER BY created_at DESC"
                : 'SELECT * FROM snap_jobs WHERE repo_id = ? ORDER BY created_at DESC LIMIT 50',
            [Variable<String>(repoId)],
          );
    return rows.map(_job).toList();
  }

  SnapJob _job(Map<String, Object?> r) => SnapJob(
        id: str(r['id']) ?? '',
        repoId: str(r['repo_id']) ?? '',
        scope: str(r['scope']) ?? 'current',
        target: str(r['target']),
        state: str(r['state']) ?? 'running',
        done: intOr(r['done']),
        total: intOr(r['total']),
        bytes: intOr(r['bytes']),
        bytesTotal: intOr(r['bytes_total']),
        canceled: intOr(r['canceled']) == 1,
        error: str(r['error']),
      );

  /// 断点续传：记录每条已完成，恢复时只补 pending。
  Future<void> markEntry({
    required String jobId,
    required String path,
    required String sha,
    required String status,
    int bytes = 0,
    String? sha256,
  }) async {
    await _store.x(
      'INSERT INTO snap_entries(job_id, path, sha, status, bytes, sha256) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(job_id, path) DO UPDATE SET status=excluded.status, bytes=excluded.bytes, sha256=excluded.sha256',
      [
        Variable<String>(jobId),
        Variable<String>(path),
        Variable<String>(sha),
        Variable<String>(status),
        Variable<int>(bytes),
        Variable<String>(sha256 ?? ''),
      ],
    );
  }

  Future<Set<String>> completedEntries(String jobId) async {
    final rows = await _store.q(
      "SELECT path FROM snap_entries WHERE job_id = ? AND status = 'done'",
      [Variable<String>(jobId)],
    );
    return rows.map((r) => str(r['path']) ?? '').where((s) => s.isNotEmpty).toSet();
  }

  Future<int> jobBytes(String jobId) async {
    final rows = await _store.q(
      'SELECT COALESCE(SUM(bytes), 0) AS total FROM snap_entries WHERE job_id = ?',
      [Variable<String>(jobId)],
    );
    return rows.isEmpty ? 0 : intOr(rows.first['total']);
  }

  Future<void> recordBytes(String jobId, int bytes, {int? total}) async {
    await _store.x(
      total == null
          ? 'UPDATE snap_jobs SET bytes = ? WHERE id = ?'
          : 'UPDATE snap_jobs SET bytes = ?, bytes_total = ? WHERE id = ?',
      total == null
          ? [Variable<int>(bytes), Variable<String>(jobId)]
          : [Variable<int>(bytes), Variable<int>(total), Variable<String>(jobId)],
    );
  }

  Future<String> exportJobsJson() async {
    final rows = await _store.q('SELECT * FROM snap_jobs ORDER BY created_at DESC LIMIT 50');
    return const JsonEncoder.withIndent('  ').convert(rows);
  }
}
