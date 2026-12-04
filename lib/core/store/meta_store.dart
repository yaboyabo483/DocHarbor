import 'package:drift/drift.dart';

import 'db.dart';

/// 通用 KV：tree etag、当前镜像、上次测速时间戳等零散状态。
extension MetaStore on Store {
  Future<String?> meta(String key) async {
    final rows = await q('SELECT value FROM meta WHERE key = ? LIMIT 1', [Variable<String>(key)]);
    return rows.isEmpty ? null : str(rows.first['value']);
  }

  Future<void> setMeta(String key, String value) async {
    await x(
      'INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
      [Variable<String>(key), Variable<String>(value)],
    );
  }

  Future<void> removeMeta(String key) async {
    await x('DELETE FROM meta WHERE key = ?', [Variable<String>(key)]);
  }
}
