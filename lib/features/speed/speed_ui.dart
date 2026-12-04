import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/motion.dart';
import '../../app/providers.dart';
import '../../core/io/logging.dart';
import '../../domain/models/speed_record.dart';
import '../common/widgets.dart';

/// §4.3.1 节点选择框：按综合延迟升序、首行标"推荐"、默认选中、确认即生效。
Future<SpeedCandidate?> showNodePicker(
  BuildContext context, {
  required List<SpeedCandidate> ranked,
  String? activeIp,
  bool dismissible = false,
  String origin = 'manual',
}) {
  return showAdaptive<SpeedCandidate>(
    context: context,
    barrierDismissible: dismissible,
    builder: (_) => _NodePickBody(ranked: ranked, activeIp: activeIp, origin: origin),
  );
}

class _NodePickBody extends ConsumerStatefulWidget {
  const _NodePickBody({required this.ranked, required this.activeIp, required this.origin});

  final List<SpeedCandidate> ranked;
  final String? activeIp;
  final String origin;

  @override
  ConsumerState<_NodePickBody> createState() => _NodePickBodyState();
}

class _NodePickBodyState extends ConsumerState<_NodePickBody> {
  late int _selected = 0;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 520, maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('选择加速节点', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  '综合延迟越低越好',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: widget.ranked.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(28),
                    child: EmptyState(
                      icon: Icons.wifi_tethering_off_rounded,
                      title: '本次没有可用节点',
                      subtitle: '继续使用直连，或稍后重测',
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: widget.ranked.length,
                    itemBuilder: (context, i) {
                      final c = widget.ranked[i];
                      final selected = i == _selected;
                      final recommended = i == 0;
                      return _NodeRow(
                        candidate: c,
                        selected: selected,
                        recommended: recommended,
                        active: (widget.activeIp ?? '').isNotEmpty && widget.activeIp == c.ip,
                        onTap: () => setState(() => _selected = i),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      await ref.read(speedProvider).skip();
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    child: const Text('跳过'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: widget.ranked.isEmpty || _busy
                        ? null
                        : () async {
                            final chosen = widget.ranked[_selected];
                            final messenger = ScaffoldMessenger.of(context);
                            setState(() => _busy = true);
                            List<String> hosts = const [];
                            try {
                              hosts = await ref.read(speedProvider).apply(chosen);
                            } catch (e) {
                              Log.w('speed', '应用节点失败：$e');
                            }
                            if (!context.mounted) return;
                            Navigator.of(context).pop(chosen);
                            // 一定要给反馈：否则用户只看到"点了没反应"
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  hosts.isEmpty
                                      ? '该节点没有通过任何域名校验，已保持直连'
                                      : '已使用 ${chosen.ip}（覆盖 ${hosts.length} 个域名）',
                                ),
                              ),
                            );
                          },
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(_busy ? '校验中…' : '确认使用'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeRow extends StatelessWidget {
  const _NodeRow({
    required this.candidate,
    required this.selected,
    required this.recommended,
    required this.active,
    required this.onTap,
  });

  final SpeedCandidate candidate;
  final bool selected;
  final bool recommended;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: Motion.of(context, ms: 160),
        curve: Motion.curve,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer.withValues(alpha: 0.45) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 18,
              color: selected ? scheme.primary : scheme.outline,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          candidate.monitorLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (recommended) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '推荐',
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: scheme.onPrimary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                      ],
                      if (active) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.check_circle, size: 13, color: scheme.tertiary),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  // 用 Wrap 而不是 Row：窄窗口下 TCP/TLS/TTFB 那串一定会挤爆
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${candidate.compositeMs.round()}ms',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      if (candidate.chinazMs != null)
                        Text(
                          '站长工具 ${candidate.chinazMs}ms',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                        ),
                      Text(
                        'TCP ${candidate.tcpMs} · TLS ${candidate.tlsMs} · TTFB ${candidate.ttfbMs}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 首次启动的全屏测速页（§4.3.2）：实时进度 + 日志流水 + 跳过。
class SpeedFirstRunPage extends ConsumerStatefulWidget {
  const SpeedFirstRunPage({super.key, required this.onDone, required this.onSkip, this.onBack});

  final void Function(List<SpeedCandidate> ranked) onDone;
  final VoidCallback onSkip;

  /// 回到上一步（换仓库）；为空时不显示。
  final VoidCallback? onBack;

  @override
  ConsumerState<SpeedFirstRunPage> createState() => _SpeedFirstRunPageState();
}

class _SpeedFirstRunPageState extends ConsumerState<SpeedFirstRunPage> {
  final List<String> _log = [];
  double _progress = 0;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final speed = ref.read(speedProvider);
    final sub = speed.events.listen((e) {
      if (!mounted) return;
      setState(() {
        _log.insert(0, e.message);
        if (_log.length > 60) _log.removeLast();
        if (e.total != null && e.total! > 0 && e.done != null) {
          _progress = (e.done! / e.total!).clamp(0, 1);
        }
      });
    });
    try {
      final run = await speed.run();
      if (!mounted) return;
      setState(() {
        _finished = true;
        _progress = 1;
      });
      widget.onDone(run.ranked);
    } catch (e) {
      if (!mounted) return;
      setState(() => _log.insert(0, '测速失败：$e'));
      widget.onSkip();
    } finally {
      await sub.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.sailing_rounded, color: scheme.primary, size: 28),
                  const SizedBox(width: 10),
                  Text('DocHarbor', style: Theme.of(context).textTheme.headlineSmall),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '首次启动：正在为你挑选最快的 GitHub 访问节点',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  minHeight: 8,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _finished ? '测速完成' : '${(_progress * 100).toStringAsFixed(0)}% · 并发探测中',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 18),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ListView.builder(
                    itemCount: _log.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(
                        _log[i],
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: i == 0 ? scheme.onSurface : scheme.outline,
                              fontFamily: 'Consolas',
                            ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.onBack != null) ...[
                      TextButton.icon(
                        onPressed: widget.onBack,
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('上一步'),
                      ),
                      const SizedBox(width: 8),
                    ],
                    TextButton(
                      onPressed: widget.onSkip,
                      child: const Text('跳过，直接使用直连'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 设置页里的测速面板：当前节点、立即测速、历史曲线。
class SpeedPanel extends ConsumerWidget {
  const SpeedPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(speedProvider);
    final scheme = Theme.of(context).colorScheme;
    final ranked = speed.ranked;
    return SectionCard(
      title: '加速节点',
      icon: Icons.bolt_rounded,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(speed.activeIp?.isEmpty ?? true ? '当前直连' : '当前 ${speed.activeIp}'),
          subtitle: Text('综合延迟 ${speed.chipLabel}'),
          trailing: FilledButton.tonal(
            onPressed: speed.running ? null : () => ref.read(speedProvider).run(),
            child: Text(speed.running ? '测速中…' : '立即测速'),
          ),
        ),
        if (speed.running)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(value: speed.progress, minHeight: 4),
          ),
        if (ranked.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SizedBox(
              height: 56,
              child: CustomPaint(
                painter: _SparkPainter(
                  values: ranked.reversed.map((c) => c.compositeMs).toList(),
                  color: scheme.primary,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        Row(
          children: [
            TextButton.icon(
              onPressed: () async {
                final list = speed.ranked;
                if (list.isEmpty) {
                  await ref.read(speedProvider).loadLatest();
                }
                if (!context.mounted) return;
                await showNodePicker(
                  context,
                  ranked: ref.read(speedProvider).ranked,
                  activeIp: ref.read(speedProvider).activeIp,
                  origin: 'settings',
                );
              },
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('打开节点选择'),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => ref.read(speedProvider).clear(),
              child: const Text('恢复直连'),
            ),
          ],
        ),
      ],
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({required this.values, required this.color});

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final minV = values.reduce((a, b) => a < b ? a : b);
    final span = (maxV - minV).abs() < 1 ? 1.0 : maxV - minV;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final y = size.height * (1 - (values[i] - minV) / span) * 0.85 + 4;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) => old.values != values || old.color != color;
}
