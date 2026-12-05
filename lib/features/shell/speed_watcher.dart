import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../speed/speed_ui.dart';

/// 首启/自动测速的节点选择框是否正开着；更新检查用它避开弹窗叠加。
final ValueNotifier<bool> speedPickerOpen = ValueNotifier<bool>(false);

/// §4.3.3 此后每次启动：后台静默测速，测完按设置决定弹选择框还是只发 Snackbar。
/// 挂在 ShellPage 之下（在 Navigator 内部），才能安全地弹窗。
class SpeedWatcher extends ConsumerStatefulWidget {
  const SpeedWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SpeedWatcher> createState() => _SpeedWatcherState();
}

class _SpeedWatcherState extends ConsumerState<SpeedWatcher> {
  Timer? _timer;
  Timer? _startup;
  bool _prompting = false;

  @override
  void initState() {
    super.initState();
    final cfg = ref.read(servicesProvider).config.value.accel;
    if (!cfg.enabled) return;

    // 启动 6s 后静默跑一次：等首屏与首次引导都落定，不抢带宽
    _startup = Timer(const Duration(seconds: 6), _tick);
    _timer = Timer.periodic(Duration(minutes: cfg.intervalMin.clamp(5, 24 * 60)), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _startup?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (!mounted || _prompting) return;
    final services = ref.read(servicesProvider);
    final speed = services.speed;
    final cfg = services.config.value.accel;
    if (!cfg.enabled || speed.running || services.controller.offline) return;

    // 结果还新鲜就不打扰
    if (await speed.store.isStale(ttl: Duration(minutes: cfg.intervalMin.clamp(5, 1440)))) {
      try {
        await speed.run(withIcmp: false);
      } catch (_) {
        return; // 静默失败，下次再说
      }
    }
    if (!mounted) return;

    final ranked = speed.ranked;
    if (ranked.isEmpty) return;
    final current = speed.currentCandidate;
    // 没有生效节点时由首次引导负责，不在这里弹
    if (current == null) return;

    final decision = await speed.decide(current, ranked);
    if (!mounted || !decision.shouldSwitch || decision.target == null) return;

    if (cfg.popupAfterTest) {
      await _openPicker();
    } else {
      _snack();
    }
  }

  Future<void> _openPicker() async {
    if (_prompting || !mounted) return;
    _prompting = true;
    speedPickerOpen.value = true;
    try {
      final speed = ref.read(speedProvider);
      await showNodePicker(
        context,
        ranked: speed.ranked,
        activeIp: speed.activeIp,
        dismissible: true,
        origin: 'auto',
      );
    } finally {
      _prompting = false;
      speedPickerOpen.value = false;
    }
  }

  void _snack() {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: const Text('已找到更快节点 · 点击切换'),
        action: SnackBarAction(label: '选择', onPressed: _openPicker),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
