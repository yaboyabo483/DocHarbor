import 'dart:async';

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
import '../update/update_watcher.dart';
import 'speed_watcher.dart';

class ShellPage extends ConsumerStatefulWidget {
  const ShellPage({super.key, this.initialTab = 0, this.docId, this.anchor, this.searchText});

  final int initialTab;
  final String? docId;
  final String? anchor;
  final String? searchText;

  @override
  ConsumerState<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends ConsumerState<ShellPage> {
  late int _tab = widget.initialTab;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _autoOpenedHome = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openFromRoute());
  }

  @override
  void didUpdateWidget(covariant ShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从别的路由（/settings、/search 等）回到本页时，把 tab 同步过来。
    // 注意 0 也要同步：搜索结果点击后 go('/doc') 会复用 ShellPage，
    // 若只处理非 0 的 initialTab，页面会停在搜索标签，看起来就是"没跳转"。
    if (oldWidget.initialTab != widget.initialTab) {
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
      await controller.openDoc(id, anchor: widget.anchor, searchText: widget.searchText);
    }
  }

  void _openDoc(String id, {String? anchor, String? searchText}) {
    ref.read(controllerProvider).openDoc(id, anchor: anchor, searchText: searchText);
    final a = anchor == null ? '' : '&a=${Uri.encodeQueryComponent(anchor)}';
    final q = searchText == null || searchText.trim().isEmpty ? '' : '&q=${Uri.encodeQueryComponent(searchText)}';
    context.go('/doc?id=${Uri.encodeQueryComponent(id)}$a$q');
  }

  void _activateReader() {
    _scaffoldKey.currentState?.closeDrawer();
    if (_tab != 0) setState(() => _tab = 0);
  }

  void _openSettings() {
    _scaffoldKey.currentState?.closeDrawer();
    if (_tab != 4) setState(() => _tab = 4);
    if (GoRouterState.of(context).uri.path != '/settings') {
      context.go('/settings');
    }
  }

  /// 首启/冷启动解析完成后，如果还没有任何阅读目标，主动打开首页或第一篇。
  /// 不依赖 boot 里的 _openFirstDoc：缓存恢复、限流重试等路径可能漏掉它。
  void _ensureHomeOpened() {
    if (_autoOpenedHome || !mounted) return;
    final c = ref.read(controllerProvider);
    if (!c.hasTree || c.currentDocId != null || c.currentFile != null || c.currentFolderPath != null) return;
    final target = c.docs.containsKey('')
        ? ''
        : (c.nav.dfsOrder.isNotEmpty ? c.nav.dfsOrder.first : (c.docs.isEmpty ? null : c.docs.keys.first));
    _autoOpenedHome = true;
    if (target != null) {
      unawaited(c.openDoc(target));
    } else if (c.docs.isEmpty) {
      c.openFolder('');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    if (controller.hasTree && controller.currentDocId == null && controller.currentFile == null && controller.currentFolderPath == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureHomeOpened());
    }

    // 仓库被清空/首启未配置：一律回到欢迎页，避免拿空目标发请求
    if (ref.watch(configStoreProvider).value.repo.url.trim().isEmpty) {
      return RepoSetupPage(onSubmit: (url) => applyRepoUrl(ref, url));
    }

    // 失败态也要留在壳里：底部导航必须可用，否则用户连设置/测速都进不去。
    //
    // 注意：只有「阅读」标签显示全屏错误/骨架。切到设置等标签时必须真的渲染对应页面，
    // 否则首次拉树失败时点「设置」body 仍然是错误页，看起来就是设置打不开——
    // 首启弱网下 GitHub 直连不通，这一条几乎必然触发。
    final failed = controller.phase == BootPhase.failed && !controller.hasTree;
    final loadingSkeleton = !failed && !controller.hasTree &&
        (controller.phase.isLoading || controller.phase == BootPhase.idle);

    Widget tabBody() => wide
        ? (_tab == 0
            ? _WideBody(onOpenDoc: _openDoc)
            : _WideTabBody(
                tab: _tab,
                onOpenDoc: _openDoc,
                onOpenSearchDoc: (id, {searchText}) {
                  setState(() => _tab = 0);
                  _openDoc(id, searchText: searchText);
                },
                onBack: () {
                  setState(() => _tab = 0);
                  context.go('/');
                },
              ))
        : _NarrowBody(tab: _tab, onTab: (i) => setState(() => _tab = i), onOpenDoc: _openDoc);

    final Widget body;
    if (failed && _tab == 0) {
      body = ErrorState(
        message: '打不开这个资料库',
        detail: controller.fatalError ?? '网络不可达，也没有本地缓存',
        onRetry: () => controller.boot(),
        secondaryLabel: '去设置',
        onSecondary: () => setState(() => _tab = 4),
      );
    } else if (loadingSkeleton && _tab == 0) {
      body = wide
          ? const Row(
              children: [
                SizedBox(width: 280, child: SkeletonList(rows: 12)),
                VerticalDivider(width: 1),
                Expanded(child: SkeletonReading()),
              ],
            )
          : const SkeletonList(rows: 14);
    } else {
      body = tabBody();
    }

    return UpdateWatcher(
      child: SpeedWatcher(
        child: Scaffold(
        key: _scaffoldKey,
        appBar: _TopBar(
          onMenu: wide ? null : () => _scaffoldKey.currentState?.openDrawer(),
          onOpenDoc: _openDoc,
          onSettings: _openSettings,
        ),
        drawer: wide ? null : Drawer(child: SafeArea(child: TreePanel(onOpenDoc: _openDoc, onActivateReader: _activateReader))),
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
      ),
    );
  }
}

class _WideTabBody extends StatelessWidget {
  const _WideTabBody({
    required this.tab,
    required this.onBack,
    required this.onOpenDoc,
    required this.onOpenSearchDoc,
  });

  final int tab;
  final VoidCallback onBack;
  final void Function(String id, {String? anchor}) onOpenDoc;
  final void Function(String id, {String? searchText}) onOpenSearchDoc;

  static const List<String> _titles = ['阅读', '目录', '搜索', '离线快照', '设置'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = tab >= 0 && tab < _titles.length ? _titles[tab] : '';

    final page = switch (tab) {
      1 => TreePanel(onOpenDoc: onOpenDoc),
      2 => SearchPage(onOpenDoc: onOpenSearchDoc),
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
  final void Function(String id, {String? anchor, String? searchText}) onOpenDoc;

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: tab,
      children: [
        ReaderPage(onOpenDoc: onOpenDoc),
        TreePanel(onOpenDoc: (id, {anchor}) {
          onTab(0);
          onOpenDoc(id, anchor: anchor);
        }, onActivateReader: () => onTab(0)),
        SearchPage(onOpenDoc: (id, {searchText}) {
          onTab(0);
          onOpenDoc(id, searchText: searchText);
        }),
        const SnapshotPage(),        const SettingsPage(),
      ],
    );
  }
}

class _TopBar extends ConsumerWidget implements PreferredSizeWidget {
  const _TopBar({this.onMenu, required this.onOpenDoc, required this.onSettings});

  final VoidCallback? onMenu;
  final void Function(String id, {String? anchor}) onOpenDoc;
  final VoidCallback onSettings;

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
          // 后台在忙时的极简提示：不弹框、不遮正文
          if (controller.loadingDoc || controller.syncing)
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: '加速节点：${speed.chipLabel}',
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            var ranked = speed.ranked;
            if (ranked.isEmpty) {
              await speed.loadLatest();
              ranked = ref.read(speedProvider).ranked;
            }
            // 没有候选就直接测一轮：否则这个按钮在首启/失败态下等于没反应
            if (ranked.isEmpty) {
              messenger.showSnackBar(
                const SnackBar(content: Text('还没有节点数据，正在测速…')),
              );
              await speed.run();
              ranked = ref.read(speedProvider).ranked;
            }
            if (!context.mounted) return;
            if (ranked.isEmpty) {
              messenger.showSnackBar(
                const SnackBar(content: Text('测速没有拿到可用节点，请检查网络后重试')),
              );
              return;
            }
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
            // 等菜单路由彻底关闭后再导航：之前同步 go('/settings') 会让
            // PopupMenuButton 停在关闭中的状态，第二次点就不弹了。
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!context.mounted) return;
              switch (value) {
                case 'refresh':
                  controller.refresh();
                case 'settings':
                  onSettings();
                case 'snapshots':
                  context.go('/snapshots');
                case 'search':
                  context.go('/search');
              }
            });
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
