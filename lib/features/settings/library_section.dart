import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/store/library_store.dart';
import '../../domain/models/snapshot_scope.dart';
import '../common/widgets.dart';

/// 离线资料库管理：本机已缓存哪些仓库、切换、导出 zip、删除。
///
/// 设计前提：所有缓存表都以 repo_id 为键，切换仓库只是换"当前指向"，
/// 旧库的数据一直留在磁盘上，所以这里能随时切回去。
class LibrarySection extends ConsumerStatefulWidget {
  const LibrarySection({super.key});

  @override
  ConsumerState<LibrarySection> createState() => _LibrarySectionState();
}

class _LibrarySectionState extends ConsumerState<LibrarySection> {
  String? _busyId;

  @override
  void initState() {
    super.initState();
    // 进入设置页就刷新一次，避免列表停留在启动时的旧快照
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(controllerProvider).refreshLibraries();
    });
  }

  Future<void> _switch(LibraryInfo lib) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('切换资料库'),
        content: Text('切换到 ${lib.displayName}？\n\n当前资料库的离线内容不会被删除，随时可以切回来。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('切换')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(controllerProvider).switchLibrary(lib);
  }

  Future<void> _delete(LibraryInfo lib) async {
    final current = lib.id == ref.read(controllerProvider).repoId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除离线资料库'),
        content: Text(
          '删除 ${lib.displayName} 的全部本地数据？\n\n'
          '正文、图片、阅读进度、收藏与笔记都会清除，无法恢复。'
          '${current ? '\n\n这是当前正在读的库，删除后会回到欢迎页。' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(controllerProvider).deleteLibrary(lib);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已删除 ${lib.displayName} 的离线数据')),
      );
    }
  }

  void _offlineAll() {
    final controller = ref.read(controllerProvider);
    if (!controller.hasTree || controller.syncing) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已开始后台离线下载，可离开设置页')),
    );
    unawaited(() async {
      await controller.saveSnapshot(SnapshotScope.repo);
      await controller.refreshLibraries();
    }());
  }

  Future<void> _export(LibraryInfo lib) async {
    setState(() => _busyId = lib.id);
    try {
      final file = await ref.read(controllerProvider).exportLibrary(lib);
      final sizeKb = (await file.length()) ~/ 1024;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已导出'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(file.path, style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: 12),
              Text(
                '$sizeKb KB · 包含 markdown 正文、图片与 manifest.json',
                style: Theme.of(ctx).textTheme.labelSmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: file.path)),
              child: const Text('复制路径'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('好')),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：$e')));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final config = ref.watch(configStoreProvider).value;
    final theme = Theme.of(context);
    final libs = controller.libraryList;

    return SectionCard(
      title: '离线资料库',
      icon: Icons.inventory_2_outlined,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: config.snapshot.auto,
          onChanged: (v) async {
            await ref.read(configStoreProvider).update(
                  (c) => c.copyWith(snapshot: c.snapshot.copyWith(auto: v)),
                );
            if (v) ref.read(controllerProvider).autoSnapshotNow();
          },
          title: const Text('自动离线库'),
          subtitle: const Text('打开资料库后在后台把整库正文与图片存到本地，断网也能整本读'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.download_for_offline_rounded),
          title: const Text('一键离线当前仓库'),
          subtitle: Text(
            controller.syncing
                ? (controller.syncProgress == null
                    ? '正在后台下载…'
                    : '${controller.syncProgress!.done}/${controller.syncProgress!.total} · ${controller.syncProgress!.label}')
                : '后台全量下载当前仓库的正文与图片，可离开设置页',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: FilledButton.tonal(
            onPressed: controller.syncing || !controller.hasTree ? null : _offlineAll,
            child: Text(controller.syncing ? '下载中' : '开始'),
          ),
        ),
        if (controller.syncing && controller.syncProgress != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: LinearProgressIndicator(value: controller.syncProgress!.ratio, minHeight: 4),
          ),
        if (libs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              '还没有任何离线数据。打开一个资料库后，读过的正文会自动缓存；开启上面的开关会整库存下来。',
              style: theme.textTheme.bodySmall,
            ),
          )
        else
          ...libs.map((lib) {
            final current = lib.id == controller.repoId;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                lib.fullyCached ? Icons.offline_pin : Icons.cloud_download_outlined,
                color: current ? theme.colorScheme.primary : null,
              ),
              title: Row(
                children: [
                  Expanded(child: Text(lib.displayName, overflow: TextOverflow.ellipsis)),
                  if (current) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text('当前', style: theme.textTheme.labelSmall),
                    ),
                  ],
                ],
              ),
              subtitle: Text(
                '${lib.bodies}/${lib.docs} 篇 · ${lib.sizeLabel} · ${lib.attachments} 张图'
                '${lib.ref.isEmpty ? '' : ' · ${lib.ref}'}',
              ),
              onTap: current ? null : () => _switch(lib),
              trailing: _busyId == lib.id
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : PopupMenuButton<String>(
                      tooltip: '更多',
                      onSelected: (v) {
                        if (v == 'export') _export(lib);
                        if (v == 'delete') _delete(lib);
                      },
                      itemBuilder: (ctx) => [
                        const PopupMenuItem(value: 'export', child: Text('导出为 ZIP')),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(current ? '删除离线数据（当前库）' : '删除离线数据'),
                        ),
                      ],
                    ),
            );
          }),
        const SizedBox(height: 4),
        Text(
          '切换资料库不会删除旧的离线内容；导出包里是 markdown 正文 + 图片 + manifest.json。',
          style: theme.textTheme.labelSmall,
        ),
      ],
    );
  }
}
