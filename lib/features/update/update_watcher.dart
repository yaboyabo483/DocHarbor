import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../shell/speed_watcher.dart';
import 'update_ui.dart';

/// 启动并进入书架后闲时检查一次更新：不阻塞首屏，不抢测速带宽。
/// 只有目录已经就绪、在线、且不在测速/离线状态时才发一次 GitHub API。
class UpdateWatcher extends ConsumerStatefulWidget {
  const UpdateWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateWatcher> createState() => _UpdateWatcherState();
}

class _UpdateWatcherState extends ConsumerState<UpdateWatcher> {
  Timer? _timer;
  bool _busy = false;
  int _attempts = 0;

  @override
  void initState() {
    super.initState();
    // 12s 后再查：让首屏、预取、测速都先落定
    _timer = Timer(const Duration(seconds: 12), _tick);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (!mounted || _busy) return;
    final services = ref.read(servicesProvider);
    final controller = services.controller;

    if (controller.offline || services.speed.running || !controller.hasTree) {
      _retry();
      return;
    }
    if (speedPickerOpen.value) {
      _retry();
      return;
    }
    if (!controller.phase.hasContent) {
      _retry();
      return;
    }

    _busy = true;
    try {
      if (!await services.update.shouldCheck()) return;
      final release = await services.update.latest();
      if (services.update.lastFailed) return;
      await services.update.markChecked();
      if (!mounted || release == null || !release.isNewer) return;
      await showUpdateDialog(context, release);
    } finally {
      _busy = false;
    }
  }

  void _retry() {
    if (!mounted || _attempts >= 12) return;
    _attempts++;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 10), _tick);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
