import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../io/logging.dart';
import 'tables.dart';

/// 刻意不用 drift 代码生成：表以 SQL 声明、查询走 customSelect/customUpdate，
/// 这样仓库里没有 .g.dart 也能离线构建，schema 演进只改 tables.dart。
class AppDb extends GeneratedDatabase {
  AppDb(super.e);

  bool _ftsReady = false;
  bool get ftsReady => _ftsReady;

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  Iterable<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => _ensureSchema(),
        onUpgrade: (m, from, to) => _ensureSchema(),
        beforeOpen: (details) async {
          await customStatement('PRAGMA journal_mode = WAL');
          await customStatement('PRAGMA synchronous = NORMAL');
          await customStatement('PRAGMA foreign_keys = ON');
          await customStatement('PRAGMA busy_timeout = 5000');
        },
      );

  Future<void> _ensureSchema() async {
    for (final sql in kSchemaStatements) {
      await customStatement(sql);
    }
    try {
      await customStatement(kFtsCreate);
      _ftsReady = true;
    } catch (e) {
      _ftsReady = false;
      Log.w('db', 'FTS5 不可用，全文搜索降级为 LIKE 扫描：$e');
    }
    await customStatement(
      'INSERT OR IGNORE INTO meta(key, value) VALUES (?, ?)',
      ['schema_version', '1'],
    );
  }

  static Future<AppDb> open(File file) async {
    final db = AppDb(NativeDatabase.createInBackground(file));
    // 触发 open + 迁移，让建表错误在启动期就暴露，而不是首个查询时。
    await db.customStatement('SELECT 1');
    return db;
  }
}

/// 缓存门面：db 不可用时全部操作静默降级为"无缓存"，正文仍可走网络。
class Store {
  Store(this.db);

  final AppDb? db;

  static Store disabled() => Store(null);

  bool get available => db != null;
  bool get ftsReady => db?.ftsReady ?? false;

  Future<List<Map<String, Object?>>> q(String sql, [List<Variable> vars = const []]) async {
    final d = db;
    if (d == null) return const [];
    try {
      final rows = await d.customSelect(sql, variables: vars).get();
      return rows.map((r) => r.data).toList(growable: false);
    } catch (e, st) {
      Log.e('db', '查询失败：$sql', e, st);
      return const [];
    }
  }

  Future<int> x(String sql, [List<Variable> vars = const []]) async {
    final d = db;
    if (d == null) return 0;
    try {
      return await d.customUpdate(sql, variables: vars);
    } catch (e, st) {
      Log.e('db', '写入失败：$sql', e, st);
      return 0;
    }
  }

  /// 批量写必须原子，否则中途失败会留下半截索引。失败返回 null，由调用方决定是否重试。
  Future<T?> tx<T>(Future<T> Function() body) async {
    final d = db;
    if (d == null) return null;
    try {
      return await d.transaction(body);
    } catch (e, st) {
      Log.e('db', '事务失败', e, st);
      return null;
    }
  }

  Future<void> close() async {
    try {
      await db?.close();
    } catch (_) {}
  }
}

int nowMs() => DateTime.now().millisecondsSinceEpoch;

String? str(Object? v) => v is String ? v : null;
int intOr(Object? v, [int fallback = 0]) => v is int ? v : (v is num ? v.toInt() : fallback);
double dblOr(Object? v, [double fallback = 0]) => v is num ? v.toDouble() : fallback;
