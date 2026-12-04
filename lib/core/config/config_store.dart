import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../io/logging.dart';
import 'config_model.dart';

/// 配置持久化：单文件 JSON、原子替换、损坏自愈（坏文件留档，不阻塞启动）。
class ConfigStore extends ChangeNotifier {
  ConfigStore._(this._file, this._config);

  final File _file;
  AppConfig _config;
  Timer? _debounce;
  bool _dirty = false;

  static Future<ConfigStore> open(File file) async {
    AppConfig cfg = AppConfig.defaults();
    if (await file.exists()) {
      try {
        final raw = await file.readAsString();
        cfg = AppConfig.decode(raw);
      } catch (e) {
        Log.e('config', '配置解析失败，使用默认值', e);
        try {
          final broken = File('${file.path}.broken');
          await file.copy(broken.path);
        } catch (_) {}
        cfg = AppConfig.defaults();
      }
    } else {
      cfg = AppConfig.defaults();
      await file.parent.create(recursive: true);
      await file.writeAsString(cfg.toPrettyJson());
    }
    return ConfigStore._(file, cfg);
  }

  AppConfig get value => _config;

  /// 任何设置改动都走这里：合并写盘做 400ms 去抖，避免拖滑块时刷爆磁盘。
  Future<void> update(AppConfig Function(AppConfig) mutate) async {
    _config = mutate(_config);
    _dirty = true;
    notifyListeners();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(save());
    });
  }

  Future<void> replace(AppConfig next) async {
    _config = next;
    notifyListeners();
    await save();
  }

  Future<void> save() async {
    if (!_dirty) return;
    try {
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(_config.toPrettyJson(), flush: true);
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
      _dirty = false;
    } catch (e) {
      Log.e('config', '配置写入失败', e);
    }
  }

  String exportJson() => _config.toPrettyJson();

  /// 导入：逐字段容错，非法值回落默认；版本号高不拒绝（向前兼容优先）。
  Future<bool> importJson(String raw) async {
    try {
      final next = AppConfig.decode(raw);
      _config = next;
      notifyListeners();
      await save();
      return true;
    } catch (e) {
      Log.w('config', '导入失败：$e');
      return false;
    }
  }

  Future<void> reset() async {
    _config = AppConfig.defaults();
    notifyListeners();
    await save();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}
