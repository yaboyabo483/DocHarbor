enum SnapshotScope {
  doc,
  dir,
  repo;

  String get label => switch (this) {
        SnapshotScope.doc => '仅当前文档',
        SnapshotScope.dir => '当前目录',
        SnapshotScope.repo => '全仓库',
      };

  String get wire => name;

  /// 配置里存的是枚举名；非法值回落"仅当前文档"。
  static SnapshotScope parse(String? raw) =>
      SnapshotScope.values.firstWhere((s) => s.name == raw, orElse: () => SnapshotScope.doc);
}
