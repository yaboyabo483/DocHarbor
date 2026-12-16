import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 便携性：Windows 发行版把全部数据放在 exe 同级 data/，不碰注册表与 AppData。
/// 便携判定只依赖一次编译期开关，运行时不做平台分支猜测。
class AppPaths {
  AppPaths._(this.root, this.portable);

  final Directory root;
  final bool portable;

  static AppPaths? _instance;

  static AppPaths get I {
    final i = _instance;
    if (i == null) {
      throw StateError('AppPaths 未初始化：main() 必须先 await AppPaths.init()');
    }
    return i;
  }

  static bool get isReady => _instance != null;

  static const bool _compilePortable = bool.fromEnvironment('DOC_HARBOR_PORTABLE', defaultValue: true);

  static Future<AppPaths> init({bool? portable, String? overrideRoot}) async {
    final usePortable = portable ?? _compilePortable;
    Directory root;
    if (overrideRoot != null) {
      root = Directory(overrideRoot);
    } else if (usePortable && Platform.isWindows) {
      // Flutter 自己的资源目录就叫 data/（flutter_assets、icudtl.dat 都在里面），
      // 所以应用数据落在 data/docharbor/，既满足"全在 exe 同目录 data/"，又不会和运行时资源混在一起。
      root = Directory(p.join(File(Platform.resolvedExecutable).parent.path, 'data', 'docharbor'));
    } else {
      Directory base;
      try {
        base = await getApplicationSupportDirectory();
      } on MissingPluginException {
        // 插件层没挂上时的兜底：Android 的 systemTemp 在 <pkg>/cache，同级就是 files
        base = Directory(p.join(Directory.systemTemp.path, '..', 'files'));
      }
      root = Directory(p.join(base.path, 'docharbor'));
    }
    await root.create(recursive: true);
    for (final sub in ['cache', 'attachments', 'logs', 'offline']) {
      await Directory(p.join(root.path, sub)).create(recursive: true);
    }
    return _instance = AppPaths._(root, usePortable && Platform.isWindows);
  }

  /// 仅测试用：注入临时目录。
  static void overrideForTest(AppPaths paths) => _instance = paths;

  Directory get cacheDir => Directory(p.join(root.path, 'cache'));
  Directory get attachmentsDir => Directory(p.join(root.path, 'attachments'));
  Directory get logsDir => Directory(p.join(root.path, 'logs'));
  Directory get offlineDir => Directory(p.join(root.path, 'offline'));

  File get configFile => File(p.join(root.path, 'config.json'));
  File get dbFile => File(p.join(root.path, 'docharbor.sqlite'));
  File get logFile => File(p.join(logsDir.path, 'docharbor.log'));

  String get displayRoot => root.path;
}
