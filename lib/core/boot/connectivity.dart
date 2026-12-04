import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// 联网判定（§5.4）：系统网络广播 + 30s 主动探测，任一通路可用才算在线。
/// 只判"能不能到达源"，不关心 Wi-Fi/蜂窝文案。
class ConnectivityWatcher {
  ConnectivityWatcher({required Future<bool> Function() probe, this.interval = const Duration(seconds: 30)})
      : _probe = probe;

  final Future<bool> Function() _probe;
  final Duration interval;

  final StreamController<bool> _controller = StreamController<bool>.broadcast();
  Stream<bool> get onChanged => _controller.stream;

  bool _online = true;
  bool get online => _online;
  bool get offline => !_online;

  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _timer;
  bool _probing = false;

  Future<void> start() async {
    try {
      _sub = Connectivity().onConnectivityChanged.listen((results) {
        final none = results.isEmpty || results.every((r) => r == ConnectivityResult.none);
        if (!none) {
          // 广播只代表链路存在，真实可达性交给 probe
          unawaited(check());
        } else {
          _set(false);
        }
      });
    } catch (_) {
      // 平台不支持广播时靠轮询
    }
    _timer = Timer.periodic(interval, (_) => unawaited(check()));
    await check();
  }

  Future<bool> check() async {
    if (_probing) return _online;
    _probing = true;
    try {
      final ok = await _probe();
      _set(ok);
      return ok;
    } catch (_) {
      _set(false);
      return false;
    } finally {
      _probing = false;
    }
  }

  void _set(bool value) {
    if (_online == value) return;
    _online = value;
    if (!_controller.isClosed) _controller.add(value);
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _sub?.cancel();
    await _controller.close();
  }
}
