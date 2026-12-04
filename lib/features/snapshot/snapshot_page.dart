import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/snapshot_scope.dart';
import '../common/widgets.dart';

/// 离线快照页：范围选择 + 体积预估 + 断点续传进度 + 同步状态。
class SnapshotPage extends ConsumerStatefulWidget {
  const SnapshotPage({super.key});

  @override
  ConsumerState<SnapshotPage> createState() => _SnapshotPageState();
}

class _SnapshotPageState extends ConsumerState<SnapshotPage> {
  SnapshotScope _scope = SnapshotScope.repo;

  @override
  void initState() {
    super.initState();
    // 默认范围来自配置，用户上次选什么就从这个响起
    _scope = SnapshotScope.parse(ref.read(configStoreProvider).value.snapshot.scope);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final config = ref.watch(configStoreProvider).value;
    final scheme = Theme.of(context).colorScheme;
    final estimate = controller.estimate(_scope);
    final progress = controller.syncProgress;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: [
        SectionCard(
          title: '保存离线副本',
          icon: Icons.download_for_offline_outlined,
          children: [
            SegmentedButton<SnapshotScope>(
              segments: [
                for (final s in SnapshotScope.values) ButtonSegment(value: s, label: Text(s.label)),
              ],
              selected: {_scope},
              onSelectionChanged: (s) => setState(() => _scope = s.first),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '预计 ${estimate.docs} 篇正文 · ${estimate.images} 张图片 · 约 ${estimate.humanBytes}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              config.snapshot.unlimited
                  ? '不限体积：按磁盘剩余空间保存，下载支持断点续传与 SHA 校验。'
                  : '上限 ${config.snapshot.maxMb} MB，超出会提示；下载支持断点续传与 SHA 校验。',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: controller.syncing
                        ? null
                        : () async {
                            final report = await controller.saveSnapshot(_scope);
                            if (!context.mounted || report == null) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  report.canceled
                                      ? '已取消，已保存 ${report.updated} 篇'
                                      : '完成：${report.updated} 篇 · ${(report.bytes / 1024).toStringAsFixed(0)} KB'
                                          '${report.failed > 0 ? ' · 失败 ${report.failed}' : ''}',
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: Text(controller.syncing ? '保存中…' : '开始保存'),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: controller.syncing ? null : () => controller.syncNow(),
                  child: const Text('立即同步'),
                ),
              ],
            ),
            if (progress != null) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: progress.ratio, minHeight: 6),
              const SizedBox(height: 6),
              Text(
                '${progress.done}/${progress.total} · ${(progress.bytes / 1024).toStringAsFixed(0)} KB · ${progress.label}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '本地库状态',
          icon: Icons.inventory_2_outlined,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('已缓存 ${controller.cachedDocCount} 篇'),
              subtitle: Text('本地优先启动时直接读这里，不碰网络'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.launch.autoSyncOnLocal,
              onChanged: (v) => ref.read(configStoreProvider).update(
                    (c) => c.copyWith(launch: c.launch.copyWith(autoSyncOnLocal: v)),
                  ),
              title: const Text('打开本地时联网自动同步'),
              subtitle: const Text('仅本地优先模式生效；关闭后完全只读'),
            ),
            if (config.launch.autoSyncOnLocal)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: config.launch.autoSyncWifiOnly,
                onChanged: (v) => ref.read(configStoreProvider).update(
                      (c) => c.copyWith(launch: c.launch.copyWith(autoSyncWifiOnly: v)),
                    ),
                title: const Text('仅 WiFi 自动同步'),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('当前数据目录'),
              subtitle: Text(ref.watch(servicesProvider).paths.displayRoot),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '历史任务',
          icon: Icons.history_rounded,
          children: [
            _JobsList(),
          ],
        ),
      ],
    );
  }
}

class _JobsList extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(servicesProvider).store;
    return FutureBuilder(
      future: ref.watch(servicesProvider).controller.syncStore.jobs(onlyRunning: false),
      builder: (context, snapshot) {
        final jobs = snapshot.data ?? const [];
        if (jobs.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('还没有快照任务', style: Theme.of(context).textTheme.labelSmall),
          );
        }
        return Column(
          children: [
            for (final job in jobs.take(8))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text('${job.scope} · ${job.state}'),
                subtitle: Text('${job.done}/${job.total} · ${(job.bytes / 1024).toStringAsFixed(0)} KB'),
              ),
            if (store.ftsReady)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('FTS5 已启用', style: Theme.of(context).textTheme.labelSmall),
              ),
          ],
        );
      },
    );
  }
}
