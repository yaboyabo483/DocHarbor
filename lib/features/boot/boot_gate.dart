import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app.dart';
import '../../app/providers.dart';
import '../../core/io/logging.dart';
import '../../core/store/meta_store.dart';
import '../../domain/models/speed_record.dart';
import '../common/widgets.dart';
import '../speed/speed_ui.dart';

/// 首次启动引导（§4.3.2）：全屏测速 → 节点选择 → 主界面。
///
/// 踩过的三个坑，全部在这里兜住：
/// 1. 测速页占据了整个 children 时，GoRouter 的 Navigator 根本没建出来，
///    rootNavigatorKey 拿不到上下文，选择框弹不出来 → 所以先切回主界面再弹。
/// 2. showDialog 的 builder 不提供 Material，必须自己套 Dialog。
/// 3. 弹窗任何异常都不能让流程卡死，catch 后直接进主界面。
class BootGate extends ConsumerStatefulWidget {
  const BootGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BootGate> createState() => _BootGateState();
}

class _BootGateState extends ConsumerState<BootGate> {
  bool? _needsSpeedTest;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final services = ref.read(servicesProvider);

    // 没有仓库：直接放行到 ShellPage，由它在 Navigator 内部渲染欢迎页。
    // 不能在这里渲染——MaterialApp.builder 在 Navigator 之上，TextField 的选区浮层会拿不到 Overlay。
    if (services.config.value.repo.url.trim().isEmpty) {
      if (!mounted) return;
      setState(() => _needsSpeedTest = false);
      return;
    }

    // 这段全是"读本地状态"的 best-effort：任何一步炸了都不该把用户挡在骨架屏上
    var needSpeed = false;
    try {
      final done = await services.store.meta('speed_first_run_done') == '1';
      final hasHistory = (await services.speed.loadLatest()) != null;
      needSpeed = !done && !hasHistory && services.config.value.accel.enabled;
    } catch (_) {
      needSpeed = false;
    }

    if (!mounted) return;
    setState(() => _needsSpeedTest = needSpeed);

    if (!needSpeed) {
      await services.controller.boot();
    }
  }

  Future<void> _finishFirstRun(List<SpeedCandidate> ranked, {bool skipped = false}) async {
    final services = ref.read(servicesProvider);

    // 先切回主界面：这样 Navigator 才存在，选择框才有地方弹，同时用户看到的是骨架而不是黑屏
    if (mounted) setState(() => _needsSpeedTest = false);
    unawaited(services.controller.boot());
    await WidgetsBinding.instance.endOfFrame;

    if (!skipped && ranked.isNotEmpty) {
      final navContext = rootNavigatorKey.currentContext;
      if (navContext != null && navContext.mounted) {
        try {
          await showNodePicker(
            navContext,
            ranked: ranked,
            activeIp: services.speed.activeIp,
            dismissible: false,
            origin: 'first_run',
          );
        } catch (e, st) {
          Log.e('boot', '首启选择框异常，跳过选择', e, st);
        }
      } else {
        Log.w('boot', '首启选择框缺少 Navigator 上下文，跳过选择');
        await services.speed.skip();
      }
    }

    try {
      await services.store.setMeta('speed_first_run_done', '1');
    } catch (_) {}
    Log.i('boot', '首次引导结束（跳过=$skipped，候选=${ranked.length}）');
  }

  @override
  Widget build(BuildContext context) {
    final need = _needsSpeedTest;
    if (need == null) {
      return const Scaffold(body: SkeletonList(rows: 10));
    }
    if (need) {
      return SpeedFirstRunPage(
        onDone: (ranked) async => _finishFirstRun(ranked),
        onSkip: () async => _finishFirstRun(const [], skipped: true),
      );
    }
    return widget.child;
  }
}
