import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/motion.dart';
import '../../app/providers.dart';
import '../../core/parse/html_inline.dart';
import '../../domain/models/snapshot_scope.dart';
import '../common/widgets.dart';
import 'file_views.dart';
import 'markdown_view.dart';

class ReaderPage extends ConsumerStatefulWidget {
  const ReaderPage({super.key, required this.onOpenDoc});

  final void Function(String id, {String? anchor}) onOpenDoc;

  @override
  ConsumerState<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<ReaderPage> {
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _anchorKeys = {};
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  Timer? _saveTimer;
  String? _lastDocId;
  final Map<int, GlobalKey> _blockKeys = {};
  final GlobalKey _sliverKey = GlobalKey();
  GlobalKey? _targetKey;
  int? _targetIndex;
  String? _pendingSearchApplied;
  bool _findOpen = false;
  final TextEditingController _findController = TextEditingController();
  List<int> _findMatches = const [];
  int _findCursor = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleAnchor());
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _scroll.dispose();
    _progress.dispose();
    _findController.dispose();
    super.dispose();
  }

  List<int> _matchesFor(String raw) {
    final query = raw.trim().toLowerCase();
    if (query.isEmpty) return const [];
    final tokens = query.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final out = <int>[];
    final blocks = ref.read(controllerProvider).blocks;
    for (var i = 0; i < blocks.length; i++) {
      final text = blocks[i].source.toLowerCase();
      if (text.contains(query) || tokens.any((t) => t.length > 1 && text.contains(t))) {
        out.add(i);
      }
    }
    return out;
  }

  void _scrollToBlock(int index) {
    if (!mounted) return;
    final firstMotion = Motion.of(context, ms: 220);
    final secondMotion = Motion.of(context, ms: 180);
    final key = _blockKeys.putIfAbsent(index, GlobalKey.new);
    setState(() {
      _targetIndex = index;
      _targetKey = key;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final ctx = key.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.08,
          duration: firstMotion,
          curve: Motion.curve,
        );
        return;
      }
      if (!_scroll.hasClients) return;
      final total = ref.read(controllerProvider).blocks.length;
      final ratio = total <= 0 ? 0.0 : index / total;
      final target = (_scroll.position.maxScrollExtent * ratio).clamp(0.0, _scroll.position.maxScrollExtent);
      _scroll.jumpTo(target);

      // 懒加载列表里目标块可能还没构建：根据当前已构建的首/尾块反复修正，
      // 直到目标进入构建范围，再用 ensureVisible 精确对齐。
      for (var attempt = 0; attempt < 8; attempt++) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final targetCtx = key.currentContext;
        if (targetCtx != null && targetCtx.mounted) {
          await Scrollable.ensureVisible(
            targetCtx,
            alignment: 0.08,
            duration: secondMotion,
            curve: Motion.curve,
          );
          return;
        }
        final ro = _sliverKey.currentContext?.findRenderObject();
        if (ro is! RenderSliverMultiBoxAdaptor || !_scroll.hasClients) return;
        final firstBox = ro.firstChild;
        final lastBox = ro.lastChild;
        if (firstBox == null || lastBox == null) return;
        final first = ro.indexOf(firstBox);
        final last = ro.indexOf(lastBox);
        if (first < 0 || last < 0) return;
        final pos = _scroll.position;
        final blocks = ref.read(controllerProvider).blocks.length.clamp(1, 1 << 20);
        if (index > last) {
          final span = (blocks - last).clamp(1, blocks);
          final step = pos.maxScrollExtent * ((index - last) / span).clamp(0.0, 1.0);
          final next = (pos.pixels + step).clamp(0.0, pos.maxScrollExtent);
          if ((next - pos.pixels).abs() < 1) return;
          _scroll.jumpTo(next);
        } else if (index < first) {
          final span = first.clamp(1, blocks);
          final step = pos.maxScrollExtent * ((first - index) / span).clamp(0.0, 1.0);
          final next = (pos.pixels - step).clamp(0.0, pos.maxScrollExtent);
          if ((next - pos.pixels).abs() < 1) return;
          _scroll.jumpTo(next);
        } else {
          return;
        }
      }
    });
  }

  void _onFindChanged(String value) {
    final matches = _matchesFor(value);
    setState(() {
      _findMatches = matches;
      _findCursor = 0;
    });
    if (matches.isNotEmpty) _scrollToBlock(matches.first);
  }

  void _findStep(int delta) {
    if (_findMatches.isEmpty) return;
    final next = (_findCursor + delta) % _findMatches.length;
    setState(() => _findCursor = next);
    _scrollToBlock(_findMatches[next]);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final value = max <= 0 ? 1.0 : (_scroll.position.pixels / max).clamp(0.0, 1.0);
    if ((value - _progress.value).abs() > 0.01) {
      // 只更新进度条，不用 setState 重建整篇文档；滚动时重建正文会让
      // MarkdownBody/图片重新布局，是"上翻一直跳"的来源之一。
      _progress.value = value;
      final controller = ref.read(controllerProvider);
      _saveTimer?.cancel();
      _saveTimer = Timer(const Duration(milliseconds: 700), () => controller.saveScroll(value));
    }
  }

  void _handleAnchor() {
    final controller = ref.read(controllerProvider);
    final anchor = controller.pendingAnchor;
    if (anchor == null) return;
    final key = _anchorKeys[anchor];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        duration: Motion.of(context, ms: 260),
        curve: Motion.curve,
        alignment: 0.02,
      );
      controller.pendingAnchor = null;
    }
  }

  Future<void> _handleLink(String text, String? href) async {
    if (href == null || href.trim().isEmpty) return;
    final controller = ref.read(controllerProvider);
    final resolved = controller.resolveForUi(href);
    if (resolved == null) return;

    if (resolved.kind == 'missing') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('目标缺失：$href')),
      );
      return;
    }
    if (resolved.kind == 'external') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('外部链接：$href'),
          action: SnackBarAction(
            label: '复制',
            onPressed: () => Clipboard.setData(ClipboardData(text: href)),
          ),
        ),
      );
      return;
    }
    if (resolved.folder != null) {
      controller.openFolder(resolved.folder!);
      return;
    }
    final docId = resolved.docId;
    if (docId != null && controller.docs.containsKey(docId)) {
      widget.onOpenDoc(docId, anchor: resolved.anchor);
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleAnchor());
      return;
    }
    if (resolved.attachment != null) {
      final entry = controller.entryAt(resolved.attachment!);
      if (entry != null) {
        await controller.openFile(entry);
        return;
      }
      await _showAttachment(resolved.attachment!);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('无法跳转：$href')));
  }

  Future<void> _showAttachment(String path) async {
    final controller = ref.read(controllerProvider);
    final media = ref.read(mediaCacheProvider);
    final node = controller.currentDoc;
    if (node == null) return;
    final matches = node.attachments.where((a) => a.path == path).toList();
    final attachment = matches.isEmpty ? null : matches.first;
    final name = attachment?.name ?? path.split('/').last;
    final url = controller.imageUrl(path);

    await showAdaptive<void>(
      context: context,
      wrapInDialog: false, // 内容自己就是 AlertDialog，别再套一层
      builder: (ctx) => AlertDialog(
        title: Text(name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('仓库内附件', style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 6),
            SelectableText(path, style: Theme.of(ctx).textTheme.labelSmall),
            if (attachment != null) ...[
              const SizedBox(height: 8),
              Text('${(attachment.bytes / 1024).toStringAsFixed(1)} KB · ${attachment.kind}'),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              if (url == null) return;
              final data = await media.bytes(url);
              if (data == null || !mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已缓存到本地（${(data.length / 1024).toStringAsFixed(0)} KB）')),
              );
            },
            child: const Text('下载到本地'),
          ),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _zoomImage(String url) async {
    final data = await ref.read(mediaCacheProvider).bytes(url);
    if (data == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        backgroundColor: Colors.transparent,
        child: GestureDetector(
          onTap: () => Navigator.of(ctx).pop(),
          child: InteractiveViewer(
            maxScale: 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.memory(data, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  String _prepare(String source) {
    final controller = ref.read(controllerProvider);
    // 先把手写 HTML 降级成 Markdown（<strong> 变 **粗**、<img> 变 ![]()），再改写相对图片地址
    final normalized = htmlToMarkdown(source);
    return normalized.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\((\S+?)(\s+"[^"]*")?\)'),
      (m) {
        final href = m.group(2)!;
        if (href.startsWith('data:')) return m.group(0)!;
        // 相对路径、以及同仓库的 github.com/blob 绝对地址，都统一转成 raw 地址；
        // 转不出来（外站图片）就保持原样。
        final absolute = controller.imageUrl(href);
        if (absolute == null) return m.group(0)!;
        final title = m.group(3) ?? '';
        return '![${m.group(1)}]($absolute$title)';
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final scheme = Theme.of(context).colorScheme;

    // 打开另一篇文章时把阅读位置归零，否则会沿用上一篇的滚动偏移。
    if (controller.currentDocId != _lastDocId) {
      _lastDocId = controller.currentDocId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _progress.value = 0;
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _handleAnchor();
      });
    }

    if (controller.currentFile != null) return const FileView();
    if (controller.currentFolderPath != null) return FolderView(path: controller.currentFolderPath!);

    if (controller.currentDocId == null) {
      return controller.hasTree
          ? const EmptyState(
              icon: Icons.auto_stories_outlined,
              title: '选一篇开始读',
              subtitle: '左侧目录是运行时解析出来的，没有固定结构',
            )
          : const SkeletonReading();
    }

    if (controller.currentMarkdown == null) {
      if (controller.offline && !controller.loadingDoc) {
        return const EmptyState(
          icon: Icons.cloud_off_rounded,
          title: '这篇还没缓存',
          subtitle: '联网后打开一次，或先保存离线副本',
        );
      }
      // 载入新文章时不再整页骨架，给一个轻量的行内提示，视线不被打断
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2)),
            const SizedBox(height: 12),
            Text('正在加载这篇…', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );
    }

    final doc = controller.currentDoc;

    // 搜索结果点进来：定位到包含关键词的第一个区块。
    final pending = controller.pendingSearchText;
    if (pending != null && pending.trim().isNotEmpty) {
      final sig = '${controller.currentDocId}|$pending|${controller.searchJumpSerial}';
      if (_pendingSearchApplied != sig) {
        _pendingSearchApplied = sig;
        controller.pendingSearchText = null;
        final matches = _matchesFor(pending);
        if (matches.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollToBlock(matches.first);
          });
        }
      }
    }

    _anchorKeys.removeWhere((key, _) => !controller.blocks.any((b) => b.anchor == key && b.anchor.isNotEmpty));
    if (controller.pendingAnchor != null) {
      // 目录面板/文内锚点跳转不经过路由，统一在这里补一次定位
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleAnchor());
    }

    return Column(
      children: [
        if (_findOpen)
          Container(
            color: scheme.surfaceContainerLow,
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _findController,
                    autofocus: true,
                    onChanged: _onFindChanged,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '在当前页面查找',
                    ),
                  ),
                ),
                Text(
                  _findMatches.isEmpty ? '0/0' : '${_findCursor + 1}/${_findMatches.length}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                IconButton(
                  tooltip: '上一处',
                  onPressed: _findMatches.isEmpty ? null : () => _findStep(-1),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                ),
                IconButton(
                  tooltip: '下一处',
                  onPressed: _findMatches.isEmpty ? null : () => _findStep(1),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                ),
                IconButton(
                  tooltip: '关闭查找',
                  onPressed: () => setState(() => _findOpen = false),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
        SizedBox(
          height: 2,
          child: ValueListenableBuilder<double>(
            valueListenable: _progress,
            builder: (context, progress, _) => LinearProgressIndicator(
              // 加载/同步时给不确定进度的那条细线，不遮挡正文
              value: controller.loadingDoc ? null : progress,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: scheme.primary.withValues(alpha: 0.7),
            ),
          ),
        ),
        Expanded(
          child: Scrollbar(
            controller: _scroll,
            child: CustomScrollView(
              controller: _scroll,
              cacheExtent: 2400,
              slivers: [
                SliverToBoxAdapter(
                  child: _Header(
                    doc: doc,
                    onFind: () => setState(() => _findOpen = !_findOpen),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  sliver: SliverList.builder(
                    key: _sliverKey,
                    itemCount: controller.blocks.length,
                    itemBuilder: (context, i) {
                      final block = controller.blocks[i];
                      final key = block.anchor.isEmpty
                          ? null
                          : _anchorKeys.putIfAbsent(block.anchor, () => GlobalKey());
                      return Container(
                        key: _targetIndex == i ? _targetKey : key,
                        constraints: const BoxConstraints(maxWidth: 760),
                        margin: const EdgeInsets.symmetric(vertical: 2),
                        child: DocMarkdown(
                          markdown: _prepare(block.source),
                          onTapLink: _handleLink,
                          onImageTap: _zoomImage,
                          // Android 上 SelectableText 会和列表滚动手势抢事件，
                          // 手指上翻时容易跳；桌面仍保留选中复制。
                          selectable: !Platform.isAndroid,
                        ),
                      );
                    },
                  ),
                ),
                SliverToBoxAdapter(child: _Footer(onOpenDoc: widget.onOpenDoc)),
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({this.doc, required this.onFind});

  final dynamic doc;
  final VoidCallback onFind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(controllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final node = doc;
    final path = node?.displayPath as String? ?? '';

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  node?.title as String? ?? '',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (node != null)
                IconButton(
                  tooltip: '在当前页面查找',
                  onPressed: onFind,
                  icon: const Icon(Icons.search_rounded, size: 20),
                ),
              if (node != null)
                IconButton(
                  tooltip: '收藏',
                  onPressed: () => controller.toggleFavorite(controller.currentDocId!),
                  icon: Icon(
                    controller.nav.nodes.containsKey(controller.currentDocId)
                        ? Icons.bookmark_add_outlined
                        : Icons.bookmark_add_outlined,
                    size: 20,
                  ),
                ),
              IconButton(
                tooltip: '保存离线副本',
                onPressed: () async {
                  final report = await controller.saveSnapshot(SnapshotScope.doc);
                  if (!context.mounted || report == null) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('已保存 ${report.updated} 篇到本地')),
                  );
                },
                icon: const Icon(Icons.download_for_offline_outlined, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                ),
              ),
              if (controller.loadingDoc)
                Text('更新中…', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary)),
              if (controller.docFromCache && !controller.offline)
                Text('缓存', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline)),
            ],
          ),
          const SizedBox(height: 8),
          Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 1),
        ],
      ),
    );
  }
}

class _Footer extends ConsumerWidget {
  const _Footer({required this.onOpenDoc});

  final void Function(String id, {String? anchor}) onOpenDoc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(controllerProvider);
    final id = controller.currentDocId;
    if (id == null) return const SizedBox.shrink();
    final prev = controller.nav.prevOf(id);
    final next = controller.nav.nextOf(id);
    final related = controller.nav.related(id, k: 5);

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5)),
          const SizedBox(height: 10),
          Row(
            children: [
              if (prev != null)
                Expanded(
                  child: _NavCard(
                    label: '上一篇',
                    title: controller.docs[prev]?.title ?? prev,
                    alignEnd: false,
                    onTap: () => onOpenDoc(prev),
                  ),
                ),
              if (prev != null && next != null) const SizedBox(width: 12),
              if (next != null)
                Expanded(
                  child: _NavCard(
                    label: '下一篇',
                    title: controller.docs[next]?.title ?? next,
                    alignEnd: true,
                    onTap: () => onOpenDoc(next),
                  ),
                ),
            ],
          ),
          if (related.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('相关文档', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final r in related)
                  ActionChip(
                    label: Text(controller.docs[r]?.title ?? r, style: const TextStyle(fontSize: 12)),
                    onPressed: () => onOpenDoc(r),
                  ),
              ],
            ),
          ],
          if (controller.nav.dangling > 0) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Icons.link_off_rounded, size: 13, color: Theme.of(context).colorScheme.outline),
                const SizedBox(width: 6),
                Text(
                  '本库共有 ${controller.nav.dangling} 处断链，已灰显',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.outline),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _NavCard extends StatelessWidget {
  const _NavCard({required this.label, required this.title, required this.alignEnd, required this.onTap});

  final String label;
  final String title;
  final bool alignEnd;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline)),
            const SizedBox(height: 2),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
