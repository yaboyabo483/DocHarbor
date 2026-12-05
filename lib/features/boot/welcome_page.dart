import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/boot/state.dart';
import '../../domain/models/repo_ref.dart';
import '../common/widgets.dart';

/// 首启第四步（§4.3.2）：仓库、测速、Token 都处理完后，目录解析期间的欢迎页。
///
/// 它做三件事：
/// 1. 在"前三步配置"和"书架"之间给出一个明确的、可停留的界面，
///    避免加载期间直接掉进还没准备好的首页；
/// 2. 把四步骤（仓库 → 测速 → Token → 解析）画出来，用户知道现在卡在哪一步；
/// 3. 解析失败时给出"重试 / 先进入书架"，绝不把用户困在黑屏或错误页里。
class FirstRunWelcomePage extends ConsumerWidget {
  const FirstRunWelcomePage({
    super.key,
    required this.repoUrl,
    required this.onRetry,
    required this.onContinue,
    required this.onBack,
  });

  final String repoUrl;

  /// 重新拉一次目录（失败态的主按钮）。
  final Future<void> Function() onRetry;

  /// 不等目录、直接进入书架（解析继续在后台跑）。
  final VoidCallback onContinue;

  /// 回到上一步（Token）。
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final controller = ref.watch(controllerProvider);
    final speed = ref.watch(speedProvider);
    final repo = RepoRef.tryParse(repoUrl) ?? RepoRef.none;
    final failed = controller.phase == BootPhase.failed && !controller.hasTree;
    final ready = controller.hasTree;
    final hasNode = (speed.activeIp ?? '').isNotEmpty;
    final tokenConfigured = ref.watch(configStoreProvider).value.repo.token.trim().isNotEmpty;

    final status = failed
        ? (controller.fatalError ?? '目录加载失败，请检查网络后重试')
        : ready
            ? '已解析 ${controller.docCount} 篇文章'
                '${controller.lenient && controller.fileCount > controller.docCount ? ' · ${controller.fileCount} 个文件' : ''}'
                ' · 来源 ${controller.sourceLabel}'
            : controller.phase == BootPhase.networkLoading
                ? '正在读取文件树…'
                : '正在连接 GitHub…';

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: FadeSlideIn(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          // 加载/收尾阶段禁用返回，避免解析还在跑时切走又把
                          // Navigator/Overlay 拆掉，Windows 和手机上都会白屏。
                          tooltip: failed ? '上一步' : null,
                          onPressed: failed ? onBack : null,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(Icons.sailing_rounded, color: scheme.onPrimaryContainer, size: 26),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('DocHarbor', style: Theme.of(context).textTheme.headlineSmall),
                            Text(
                              '第 4 步 / 共 4 步 · 解析目录',
                              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Text(
                      ready ? '目录已就绪，正在进入书架' : '正在解析目录',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '正在读取仓库文件树，大仓库可能需要十几秒。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.7,
                          ),
                    ),
                    const SizedBox(height: 18),
                    // 操作区放在步骤卡之前：720p 窗口下卡片会把底部挤出屏幕，
                    // "重试 / 跳过等待"必须先看得见，不能要求用户先滚动。
                    if (failed)
                      _FailedActions(
                        detail: controller.fatalError,
                        onRetry: onRetry,
                        onContinue: onContinue,
                      )
                    else ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: ready ? 1 : null,
                          minHeight: 6,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(Icons.tips_and_updates_outlined, size: 15, color: scheme.outline),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              ready ? '正在进入书架…' : '解析完成后自动进入书架',
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                            ),
                          ),
                          if (!ready)
                            TextButton(
                              onPressed: onContinue,
                              child: const Text('跳过等待，先进书架'),
                            ),
                        ],
                      ),
                    ],
                    if (controller.warning != null && !failed) ...[
                      const SizedBox(height: 4),
                      Text(
                        controller.warning!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.error),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Column(
                          children: [
                            _StepTile(
                              index: 1,
                              title: '选择资料库',
                              subtitle: repo.isConfigured ? repo.fullName : repoUrl,
                              state: _StepState.done,
                            ),
                            _Connector(done: true),
                            _StepTile(
                              index: 2,
                              title: '测速选节点',
                              subtitle: hasNode
                                  ? '已使用 ${speed.activeIp} · ${speed.chipLabel}'
                                  : '保持直连（没有可用节点，或已跳过）',
                              state: _StepState.done,
                            ),
                            _Connector(done: true),
                            _StepTile(
                              index: 3,
                              title: 'GitHub Token',
                              subtitle: tokenConfigured
                                  ? '已配置 · 额度 5000 次/小时'
                                  : '已跳过 · 匿名 60 次/小时',
                              state: _StepState.done,
                            ),
                            _Connector(done: ready),
                            _StepTile(
                              index: 4,
                              title: '解析目录',
                              subtitle: status,
                              state: failed
                                  ? _StepState.failed
                                  : ready
                                      ? _StepState.done
                                      : _StepState.active,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '仓库内容只读、只缓存到本机；不登录、不上传任何数据。',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _StepState { done, active, failed, pending }

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.index,
    required this.title,
    required this.subtitle,
    required this.state,
  });

  final int index;
  final String title;
  final String subtitle;
  final _StepState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (state) {
      _StepState.done => scheme.primary,
      _StepState.active => scheme.primary,
      _StepState.failed => scheme.error,
      _StepState.pending => scheme.outline,
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 30,
          height: 30,
          child: state == _StepState.active
              ? Padding(
                  padding: const EdgeInsets.all(5),
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: color),
                )
              : Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: state == _StepState.pending
                        ? Colors.transparent
                        : color.withValues(alpha: 0.14),
                    border: Border.all(color: color.withValues(alpha: 0.6)),
                  ),
                  child: Icon(
                    switch (state) {
                      _StepState.done => Icons.check_rounded,
                      _StepState.failed => Icons.close_rounded,
                      _ => Icons.circle_outlined,
                    },
                    size: 15,
                    color: color,
                  ),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '$index. ',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                    ),
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: state == _StepState.pending ? scheme.onSurfaceVariant : scheme.onSurface,
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: state == _StepState.failed ? scheme.error : scheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Connector extends StatelessWidget {
  const _Connector({required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 14),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: 2,
          height: 14,
          margin: const EdgeInsets.symmetric(vertical: 2),
          color: (done ? scheme.primary : scheme.outlineVariant).withValues(alpha: 0.5),
        ),
      ),
    );
  }
}

class _FailedActions extends StatelessWidget {
  const _FailedActions({required this.detail, required this.onRetry, required this.onContinue});

  final String? detail;
  final Future<void> Function() onRetry;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.errorContainer.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.cloud_off_rounded, size: 18, color: scheme.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  detail == null || detail!.isEmpty ? '目录没能加载出来，可以先重试或先进入书架。' : detail!,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '也可以先进入书架，从设置里换仓库或补 Token。',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试加载'),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: onContinue,
              icon: const Icon(Icons.menu_book_rounded, size: 18),
              label: const Text('先进入书架'),
            ),
          ],
        ),
      ],
    );
  }
}
