import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app.dart';
import '../../app/providers.dart';
import '../../core/config/config_store.dart';
import '../../core/io/logging.dart';
import '../../core/store/meta_store.dart';
import '../../domain/models/speed_record.dart';
import '../common/widgets.dart';
import '../speed/speed_ui.dart';
import 'token_step_page.dart';
import 'welcome_page.dart';

/// 首次启动引导（§4.3.2），顺序固定为：
///
/// **仓库 → 测速选节点 → GitHub Token → 解析目录 → 书架**
///
/// 测速必须排在解析前面：国内直连 GitHub 经常不通，先把节点选好，目录才拉得下来。
/// 第三步给 Token 一个独立页面（匿名 60 次/小时很容易在首次解析时被限流），
/// 教程按钮在页内展开，不依赖 Navigator。解析期间停在欢迎页，加载完再进书架。
///
/// 旧实现只在 initState 判断一次"仓库是否为空"：首启仓库为空 → 直接放行到欢迎页；
/// 用户提交仓库后 BootGate 不再重新判断，于是永远跳过测速，直接掉进首页
/// （首次拉树失败时首页还是错误页，设置也进不去）。现在监听配置变化并显式分步。
class BootGate extends ConsumerStatefulWidget {
  const BootGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BootGate> createState() => _BootGateState();
}

enum _GateStep { deciding, speed, token, welcome, done }

class _BootGateState extends ConsumerState<BootGate> {
  _GateStep _step = _GateStep.deciding;
  bool _journeyRunning = false;
  bool _journeyDone = false;
  String _lastUrl = '';
  int _parseRun = 0;

  static const String _speedDoneKey = 'speed_first_run_done';
  static const String _tokenDoneKey = 'token_first_run_done';
  static const String _parseDoneKey = 'parse_first_run_done';

  @override
  void initState() {
    super.initState();
    _lastUrl = ref.read(configStoreProvider).value.repo.url.trim();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  // ---- 初始判定 ----

  Future<void> _bootstrap() async {
    final services = ref.read(servicesProvider);

    if (_lastUrl.isEmpty) {
      // 没有仓库：交给 ShellPage 在 Navigator 内部渲染欢迎页。
      _setStep(_GateStep.done);
      return;
    }

    final needSpeed = await _speedPending();
    final needToken = await _tokenPending();
    final needParse = await _parsePending();
    if (!mounted) return;

    if (!needSpeed && !needToken && !needParse) {
      _journeyDone = true;
      _setStep(_GateStep.done);
      unawaited(services.controller.boot());
      return;
    }
    if (needSpeed) {
      _startSpeed();
      return;
    }
    if (needToken) {
      _startToken();
      return;
    }
    await _startParse();
  }

  Future<bool> _speedPending() async {
    final services = ref.read(servicesProvider);
    if (!services.config.value.accel.enabled) return false;
    try {
      if (await services.store.meta(_speedDoneKey) == '1') return false;
      return (await services.speed.loadLatest()) == null;
    } catch (e) {
      Log.w('boot', '读取首启测速状态失败：$e');
      return false;
    }
  }

  Future<bool> _tokenPending() async {
    final services = ref.read(servicesProvider);
    if (services.config.value.repo.token.trim().isNotEmpty) return false;
    try {
      return await services.store.meta(_tokenDoneKey) != '1';
    } catch (e) {
      Log.w('boot', '读取首启 Token 状态失败：$e');
      return false;
    }
  }

  Future<bool> _parsePending() async {
    try {
      return await ref.read(servicesProvider).store.meta(_parseDoneKey) != '1';
    } catch (e) {
      Log.w('boot', '读取首启解析状态失败：$e');
      return false;
    }
  }

  // ---- 第二步：测速 ----

  void _startSpeed() {
    if (!mounted) return;
    _journeyRunning = true;
    _setStep(_GateStep.speed);
  }

  Future<void> _finishFirstRun(List<SpeedCandidate> ranked, {bool skipped = false}) async {
    final services = ref.read(servicesProvider);
    _journeyDone = true;

    // 先切回主界面：这样 Navigator 才存在，选择框才有地方弹
    _setStep(_GateStep.done);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;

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

    // 测速这一步算完成；即使后面目录解析失败，也不要每次启动重新测速
    try {
      await services.store.setMeta(_speedDoneKey, '1');
    } catch (_) {}
    Log.i('boot', '首启测速结束（跳过=$skipped，候选=${ranked.length}）');

    // 第三步：Token（没填过才出现）
    if (await _tokenPending()) {
      if (!mounted) return;
      _journeyRunning = false;
      _startToken();
      return;
    }
    _journeyRunning = false;
    await _startParse();
  }

  // ---- 第三步：Token ----

  void _startToken() {
    if (!mounted) return;
    _journeyRunning = true;
    _setStep(_GateStep.token);
  }

  Future<void> _saveToken(String token) async {
    final services = ref.read(servicesProvider);
    if (token.isNotEmpty) {
      await services.config.update((c) => c.copyWith(repo: c.repo.copyWith(token: token)));
      Log.i('boot', '首启已保存 Token（${token.length} 字符）');
    } else {
      Log.i('boot', '首启跳过 Token，使用匿名额度');
    }
    try {
      await services.store.setMeta(_tokenDoneKey, '1');
    } catch (_) {}
    _journeyRunning = false;
    await _startParse();
  }

  // ---- 第三步：解析目录（欢迎页停留在这里） ----

  Future<void> _startParse() async {
    final services = ref.read(servicesProvider);
    final run = ++_parseRun;
    _journeyRunning = true;
    _setStep(_GateStep.welcome);

    try {
      await services.controller.boot();
    } catch (e, st) {
      Log.e('boot', '首启加载目录异常', e, st);
    }
    if (!mounted || run != _parseRun) {
      _journeyRunning = false;
      return;
    }

    if (services.controller.hasTree) {
      try {
        await services.store.setMeta(_parseDoneKey, '1');
      } catch (_) {}
      // 让用户看到"目录已就绪"再走
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    if (!mounted || run != _parseRun) {
      _journeyRunning = false;
      return;
    }
    _journeyRunning = false;
    if (services.controller.hasTree && _step == _GateStep.welcome) {
      _setStep(_GateStep.done);
    }
  }

  Future<void> _retryBoot() async {
    final services = ref.read(servicesProvider);
    final run = ++_parseRun;
    try {
      await services.controller.boot();
    } catch (e, st) {
      Log.e('boot', '重试加载目录失败', e, st);
    }
    if (!mounted || run != _parseRun) return;
    if (services.controller.hasTree) {
      try {
        await services.store.setMeta(_parseDoneKey, '1');
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (mounted && run == _parseRun && _step == _GateStep.welcome) {
        _setStep(_GateStep.done);
      }
    }
  }

  /// 解析太慢时先放行到书架：boot 仍在后台跑，成功后会自己刷新首页。
  void _skipParse() {
    if (!mounted) return;
    _parseRun++;
    _setStep(_GateStep.done);
  }

  // ---- 上一步 ----

  /// 回到仓库输入：清空地址后 ShellPage 会渲染欢迎页。
  void _backToRepo() {
    final services = ref.read(servicesProvider);
    _parseRun++;
    _journeyRunning = false;
    _journeyDone = false;
    _setStep(_GateStep.done);
    unawaited(services.config.update((c) => c.copyWith(repo: c.repo.copyWith(url: ''))));
  }

  void _backFromToken() {
    if (!mounted) return;
    if (ref.read(configStoreProvider).value.accel.enabled) {
      _journeyRunning = true;
      _setStep(_GateStep.speed);
    } else {
      _backToRepo();
    }
  }

  void _backFromParse() {
    if (!mounted) return;
    _parseRun++;
    _journeyRunning = true;
    _setStep(_GateStep.token);
  }

  void _setStep(_GateStep step) {
    if (!mounted || _step == step) return;
    setState(() => _step = step);
  }

  /// 用户在设置里换仓库（或清空后重新填）时重新判断首启流程。
  Future<void> _onRepoChanged() async {
    final needSpeed = await _speedPending();
    if (!mounted) return;
    if (needSpeed) {
      _startSpeed();
      return;
    }
    final needToken = await _tokenPending();
    if (!mounted) return;
    if (needToken) {
      _startToken();
      return;
    }
    final needParse = await _parsePending();
    if (!mounted) return;
    if (!needParse) {
      _journeyDone = true;
      _setStep(_GateStep.done);
      unawaited(ref.read(servicesProvider).controller.boot());
      return;
    }
    await _startParse();
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    // 首启欢迎页提交仓库后，配置会在 Navigator 内部被写入；这里必须重新判断。
    ref.listen<ConfigStore>(configStoreProvider, (prev, next) {
      final url = next.value.repo.url.trim();
      if (url == _lastUrl) return;
      _lastUrl = url;
      if (url.isEmpty) {
        _journeyDone = false;
        _setStep(_GateStep.done);
        return;
      }
      if (_journeyDone || _journeyRunning) return;
      unawaited(_onRepoChanged());
    });

    final navigation = widget.child;
    final Widget? overlay = switch (_step) {
      _GateStep.deciding => const Scaffold(body: SkeletonList(rows: 10)),
      _GateStep.welcome => FirstRunWelcomePage(
          repoUrl: ref.watch(configStoreProvider).value.repo.url,
          onRetry: _retryBoot,
          onContinue: _skipParse,
          onBack: _backFromParse,
        ),
      _GateStep.speed => SpeedFirstRunPage(
          onDone: (ranked) async => _finishFirstRun(ranked),
          onSkip: () async => _finishFirstRun(const [], skipped: true),
          onBack: _backToRepo,
        ),
      _GateStep.token => TokenStepPage(onDone: _saveToken, onBack: _backFromToken),
      _GateStep.done => null,
    };

    if (overlay == null) return navigation;

    // 关键：首启步骤用 Stack 盖在 Navigator 上，不能把 Navigator 从树里换掉。
    // 之前 _step 切换时整棵 Navigator/GoRouter 被卸载再挂回，Windows 上会
    // 出现"解析成功但首页白屏"——路由状态已经丢了。
    //
    // 覆盖层自己再包一个 Overlay：Tooltip 等 OverlayPortal 需要祖先 Overlay，
    // 而 Stack 里的页面与 Navigator 的 Overlay 是兄弟不是祖先，鼠标碰到
    // 返回箭头时 Tooltip 会抛 "No Overlay widget found" 并白屏。
    return Stack(
      fit: StackFit.expand,
      children: [
        navigation,
        Overlay(
          // initialEntries 只在 Overlay 首次创建时生效，按步骤换 key 强制重建，
          // 否则从测速页切到 Token/解析页时还停在旧页面上。
          key: ValueKey(_step),
          initialEntries: [
            OverlayEntry(builder: (_) => overlay),
          ],
        ),
      ],
    );
  }
}
