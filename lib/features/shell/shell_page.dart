import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/boot/state.dart';
import '../boot/repo_setup_page.dart';
import '../common/widgets.dart';
import '../reader/reader_page.dart';
import '../search/search_page.dart';
import '../settings/settings_page.dart';
import '../shell/tree_panel.dart';
import '../snapshot/snapshot_page.dart';
import '../speed/speed_ui.dart';
import 'speed_watcher.dart';

class ShellPage extends ConsumerStatefulWidget {
  const ShellPage({super.key, this.initialTab = 0, this.docId, this.anchor});

  final int initialTab;
  final String? docId;
  final String? anchor;

  @override
  ConsumerState<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends ConsumerState<ShellPage> {
  late int _tab = widget.initialTab;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openFromRoute());
  }

  @override
  void didUpdateWidget(covariant ShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从别的路由（/settings 等）回到本页时，把 tab 同步过来；
    // 否则宽屏下点"设置"只会重建同样的三栏，看起来就是"打不开"。
    if (oldWidget.initialTab != widget.initialTab && widget.initialTab != 0) {
      setState(() => _tab = widget.initialTab);
    }
    if (oldWidget.docId != widget.docId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openFromRoute());
    }
  }

  Future<void> _openFromRoute() async {
    final id = widget.docId;
    if (id == null || !mounted) return;
    final controller = ref.read(controllerProvider);
    if (controller.docs.containsKey(id) && controller.currentDocId != id) {
      await controller.openDoc(id, anchor: widget.anchor);
    }
  }

  void _openDoc(String id, {String? anchor}) {
    ref.read(controllerProvider).openDoc(id, anchor: anchor);
    final a = anchor == null ? '' : '&a=${Uri.encodeQueryComponent(anchor)}';
    context.go('/doc?id=${Uri.encodeQueryComponent(id)}$a');
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    // 仓库被清空/首启未配置：一律回到欢迎页，避免拿空目标发请求
    if (ref.watch(configStoreProvider).value.repo.url.trim().isEmpty) {
      return RepoSetupPage(onSubmit: (url) => applyRepoUrl(ref, url));
    }

    if (controller.phase == BootPhase.failed && !controller.hasTree) {
      return Scaffold(
        appBar: AppBar(title: const Text('DocHarbor')),
        body: ErrorState(
          message: '打不开这个资料库',
          detail: controller.fatalError ?? '网络不可达，也没有本地缓存',
          onRetry: () => controller.boot(),
          secondaryLabel: '去设置',
          onSecondary: () => context.go('/settings'),
        ),
      );
    }

    final loadingSkeleton = !controller.hasTree && (controller.phase.isLoading || controller.phase == BootPhase.idle);
    final body = loadingSkeleton
        ? (wide
            ? const Row(
                children: [
                  SizedBox(width: 280, child: SkeletonList(rows: 12)),
                  VerticalDivider(width: 1),
                  Expanded(child: SkeletonReading()),
                ],
              )
            : const SkeletonList(rows: 14))
        : wide
            ? (_tab == 0
                ? _WideBody(onOpenDoc: _openDoc)
                : _WideTabBody(
                    tab: _tab,
                    onOpenDoc: _openDoc,
                    onBack: () {
                      setState(() => _tab = 0);
                      context.go('/');
                    },
                  ))
            : _NarrowBody(tab: _tab, onTab: (i) => setState(() => _tab = i), onOpenDoc: _openDoc);

    return SpeedWatcher(
      child: Scaffold(
        key: _scaffoldKey,
        appBar: _TopBar(
          onMenu: wide ? null : () => _scaffoldKey.currentState?.openDrawer(),
          onOpenDoc: _openDoc,
        ),
        drawer: wide ? null : Drawer(child: SafeArea(child: TreePanel(onOpenDoc: _openDoc))),
        body: Column(
          children: [
            const _StatusStrip(),
            Expanded(child: body),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                height: 62,
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: '阅读'),
                  NavigationDestination(icon: Icon(Icons.account_tree_outlined), selectedIcon: Icon(Icons.account_tree), label: '目录'),
                  NavigationDestination(icon: Icon(Icons.search), label: '搜索'),
                  NavigationDestination(icon: Icon(Icons.download_for_offline_outlined), selectedIcon: Icon(Icons.download_for_offline), label: '快照'),
                  NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: '设置'),
                ],
              ),
      ),
    );
  }
}

class _WideTabBody extends StatelessWidget {
  const _WideTabBody({required this.tab, required this.onBack, required this.onOpenDoc});

  final int tab;
  final VoidCallback onBack;
  final void Function(String id, {String? anchor}) onOpenDoc;

  static const List<String> _titles = ['阅读', '目录', '搜索', '离线快照', '设置'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = tab >= 0 && tab < _titles.length ? _titles[tab] : '';

    final page = switch (tab) {
      1 => TreePanel(onOpenDoc: onOpenDoc),
      2 => const SearchPage(),
      3 => const SnapshotPage(),
      4 => const SettingsPage(),
      _ => const SizedBox.shrink(),
    };

    return Column(
      children: [
        Material(
          color: scheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: const Text('返回阅读'),
                ),
                const SizedBox(width: 4),
                Text(title, style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(child: page),
      ],
    );
  }
}

class _WideBody extends StatelessWidget {
  const _WideBody({required this.onOpenDoc});

  final void Function(String id, {String? anchor}) onOpenDoc;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 286, child: TreePanel(onOpenDoc: onOpenDoc)),
        const VerticalDivider(width: 1),
        Expanded(child: ReaderPage(onOpenDoc: onOpenDoc)),
        const VerticalDivider(width: 1),
        SizedBox(width: 258, child: OutlinePanel(onOpenDoc: onOpenDoc)),
      ],
    );
  }
}

class _NarrowBody extends StatelessWidget {
  const _NarrowBody({required this.tab, required this.onTab, required this.onOpenDoc});

  final int tab;
  final void Function(int) onTab;
  final void Function(String id, {String? anchor}) onOpenDoc;

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: tab,
      children: [
        ReaderPage(onOpenDoc: onOpenDoc),
        TreePanel(onOpenDoc: (id, {anchor}) {
          onTab(0);
          onOpenDoc(id, anchor: anchor);
        }),
        const SearchPage(),
        const SnapshotPage(),
        const SettingsPage(),
      ],
    );
  }
}

class _TopBar extends ConsumerWidget implements PreferredSizeWidget {
  const _TopBar({this.onMenu, required this.onOpenDoc});

  final VoidCallback? onMenu;
  final void Function(String id, {String? anchor}) onOpenDoc;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(controllerProvider);
    final speed = ref.watch(speedProvider);
    final scheme = Theme.of(context).colorScheme;

    return AppBar(
      leading: onMenu == null
          ? null
          : IconButton(onPressed: onMenu, icon: const Icon(Icons.menu), tooltip: '目录'),
      titleSpacing: onMenu == null ? 16 : 0,
      title: Row(
        children: [
          Icon(Icons.sailing_rounded, color: scheme.primary, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.repoName,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: '加速节点：${speed.chipLabel}',
          onPressed: () async {
            final ranked = speed.ranked;
            if (ranked.isEmpty) {
              await speed.loadLatest();
            }
            if (!context.mounted) return;
            await showNodePicker(
              context,
              ranked: ref.read(speedProvider).ranked,
              activeIp: speed.activeIp,
              dismissible: true,
            );
          },
          icon: Icon(
            speed.activeIp?.isNotEmpty == true ? Icons.bolt_rounded : Icons.speed_rounded,
            color: speed.activeIp?.isNotEmpty == true ? scheme.primary : null,
          ),
        ),
        IconButton(
          tooltip: controller.manualOffline ? '退出离线模式' : '离线阅读',
          onPressed: () => ref.read(controllerProvider).setManualOffline(!controller.manualOffline),
          icon: Icon(
            controller.manualOffline ? Icons.offline_pin : Icons.offline_pin_outlined,
            color: controller.manualOffline ? scheme.primary : null,
          ),
        ),
        PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'refresh':
                controller.refresh();
              case 'settings':
                context.go('/settings');
              case 'snapshots':
                context.go('/snapshots');
              case 'search':
                context.go('/search');
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'refresh', child: Text('刷新')),
            PopupMenuItem(value: 'search', child: Text('搜索')),
            PopupMenuItem(value: 'snapshots', child: Text('离线快照')),
            PopupMenuItem(value: 'settings', child: Text('设置')),
          ],
        ),
        const SizedBox(width: 6),
      ],
    );
  }
}

/// 离线灰条 + 同步细进度条：两者都在顶部，不打断阅读。
class _StatusStrip extends ConsumerWidget {
  const _StatusStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(controllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final progress = controller.syncProgress;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (controller.warning != null && controller.warning!.contains('限流'))
          Material(
            color: scheme.errorContainer.withOpacity(0.55),
            child: InkWell(
              onTap: () => context.go('/settings'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                child: Row(
                  children: [
                    Icon(Icons.speed_rounded, size: 14, color: scheme.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'GitHub 限流：匿名 60 次/小时，去设置填个 Token 可提到 5000',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onErrorContainer),
                      ),
                    ),
                    Text('去设置', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary)),
                  ],
                ),
              ),
            ),
          ),
        if (controller.offline && controller.hasTree)
          Material(
            color: scheme.surfaceContainerHighest,
            child: InkWell(
              onTap: () => controller.refresh(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                child: Row(
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '离线阅读中 · 缓存 ${controller.cachedDocCount} 篇可用',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    Text('重试', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary)),
                  ],
                ),
              ),
            ),
          ),
        if (progress != null)
          SizedBox(
            height: 2,
            child: LinearProgressIndicator(value: progress.ratio, minHeight: 2),
          ),
      ],
    );
  }
}
