import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/parse/file_kind.dart';
import '../../core/parse/nav_build.dart';
import '../../domain/models/quality.dart';
import '../common/widgets.dart';

class TreePanel extends ConsumerStatefulWidget {
  const TreePanel({super.key, required this.onOpenDoc, this.onActivateReader});

  final void Function(String id, {String? anchor}) onOpenDoc;

  /// 窄屏下点文件/目录后切回阅读标签。
  final VoidCallback? onActivateReader;

  @override
  ConsumerState<TreePanel> createState() => _TreePanelState();
}

class _TreePanelState extends ConsumerState<TreePanel> {
  final Set<String> _expanded = {};
  String _filter = '';
  bool _initialized = false;

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final config = ref.watch(configStoreProvider).value;
    final scheme = Theme.of(context).colorScheme;

    if (!controller.hasTree) {
      return const SkeletonList(rows: 12);
    }

    if (!_initialized) {
      // 首屏展开第一层目录，进库就能看到结构
      for (final n in controller.repoTree.roots.take(8)) {
        if (n.isFolder && n.children.isNotEmpty) _expanded.add(n.path);
      }
      _initialized = true;
    }

    final rows = _flatten(controller.repoTree.roots, _expanded, 0)
        .where((r) => _filter.isEmpty ? true : r.node.name.toLowerCase().contains(_filter.toLowerCase()))
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            decoration: InputDecoration(
              hintText: '筛选目录',
              prefixIcon: const Icon(Icons.filter_alt_outlined, size: 18),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              suffixIcon: controller.docCount > 0
                  ? Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          controller.lenient
                              ? '${controller.docCount} 篇 · ${controller.repoTree.fileCount} 文件'
                              : '${controller.docCount} 篇',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                        ),
                      ),
                    )
                  : null,
            ),
            onChanged: (v) => setState(() => _filter = v.trim()),
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? const EmptyState(
                  icon: Icons.filter_alt_off_rounded,
                  title: '没有匹配的目录',
                  subtitle: '换个关键词，或清空筛选',
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    final node = row.node;
                    final doc = node.doc;
                    final current = node.isFile
                        ? controller.isCurrentFile(node.path)
                        : (node.isDoc ? controller.isCurrentDoc(doc!.id) : controller.isCurrentFolder(node.path));
                    final saturation = doc == null ? 1.0 : doc.qualityScore.clamp(0.45, 1.0);
                    return _TreeTile(
                      node: node,
                      depth: row.depth,
                      expanded: _expanded.contains(node.path),
                      current: current,
                      saturation: saturation,
                      badge: doc != null && config.ui.qualityBadges && doc.quality.needsBadge ? doc.quality.label : null,
                      onToggle: node.isFolder && node.children.isNotEmpty
                          ? () => setState(() {
                                if (!_expanded.remove(node.path)) _expanded.add(node.path);
                              })
                          : null,
                      onTap: () {
                        if (node.isFile) {
                          widget.onActivateReader?.call();
                          controller.openFile(node.file!);
                        } else if (node.isDoc) {
                          widget.onOpenDoc(doc!.id);
                        } else {
                          widget.onActivateReader?.call();
                          controller.openFolder(node.path);
                        }
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  List<({RepoTreeNode node, int depth})> _flatten(List<RepoTreeNode> roots, Set<String> expanded, int depth) {
    final out = <({RepoTreeNode node, int depth})>[];
    for (final n in roots) {
      out.add((node: n, depth: depth));
      if (n.isFolder && expanded.contains(n.path)) {
        out.addAll(_flatten(n.children, expanded, depth + 1));
      }
    }
    return out;
  }
}

class _TreeTile extends StatelessWidget {
  const _TreeTile({
    required this.node,
    required this.depth,
    required this.expanded,
    required this.current,
    required this.saturation,
    required this.onTap,
    this.onToggle,
    this.badge,
  });

  final RepoTreeNode node;
  final int depth;
  final bool expanded;
  final bool current;
  final double saturation;
  final String? badge;
  final VoidCallback onTap;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final kind = node.isFile ? FileKinds.of(node.path, size: node.file?.size ?? 0) : null;
    final leadingIcon = node.isFile
        ? switch (kind!) {
            FileKind.markdown => Icons.article_outlined,
            FileKind.image => Icons.image_outlined,
            FileKind.text => Icons.code_rounded,
            FileKind.binary => Icons.insert_drive_file_outlined,
          }
        : (node.isDoc ? Icons.article_outlined : Icons.folder_outlined);
    final showArrow = node.isFolder && node.children.isNotEmpty;

    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: EdgeInsets.fromLTRB(4.0 + depth * 14, 6, 8, 6),
        decoration: BoxDecoration(
          color: current ? scheme.primaryContainer.withValues(alpha: 0.55) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              height: 24,
              child: showArrow
                  ? InkResponse(
                      onTap: onToggle,
                      radius: 12,
                      child: Icon(
                        expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                        size: 18,
                        color: scheme.outline,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Icon(leadingIcon, size: 15, color: node.isFile ? scheme.outline : scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: (node.isFolder && !node.isDoc ? scheme.onSurfaceVariant : scheme.onSurface)
                          .withValues(alpha: saturation),
                      fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                    ),
              ),
            ),
            if (badge != null)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: QualityBadge(label: badge!, saturation: saturation),
              ),
          ],
        ),
      ),
    );
  }
}

/// 右侧：本文目录 + 元数据卡 + 相关文档。
class OutlinePanel extends ConsumerWidget {
  const OutlinePanel({super.key, required this.onOpenDoc});

  final void Function(String id, {String? anchor}) onOpenDoc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(controllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final outline = controller.outline;
    final doc = controller.currentDoc;

    if (controller.currentFolderPath != null) {
      final path = controller.currentFolderPath!;
      return ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.folder_open_rounded, size: 18, color: scheme.primary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(controller.folderTitle(path), style: Theme.of(context).textTheme.titleSmall)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(path.isEmpty ? '仓库根目录' : path, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline)),
                  const SizedBox(height: 8),
                  QualityBadge(label: '${controller.folderFiles(path).length} 个文件', saturation: 1),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (controller.currentFile != null) {
      final f = controller.currentFile!;
      final kind = FileKinds.of(f.path, size: f.size);
      return ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.insert_drive_file_outlined, size: 18, color: scheme.primary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(f.name, style: Theme.of(context).textTheme.titleSmall)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(f.path, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      QualityBadge(label: FileKinds.label(kind), saturation: 1),
                      if (f.size > 0) QualityBadge(label: _size(f.size), saturation: 1),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        if (doc != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(doc.title, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  Text(
                    doc.displayPath,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      QualityBadge(label: doc.quality.label, saturation: doc.qualityScore),
                      if (doc.attachments.isNotEmpty)
                        QualityBadge(label: '附件 ${doc.attachments.length}', saturation: 1),
                      if (doc.bytes > 0) QualityBadge(label: _size(doc.bytes), saturation: 1),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text('本文目录', style: Theme.of(context).textTheme.labelMedium),
        ),
        if (outline.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '这篇没有小标题',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.outline),
            ),
          )
        else
          for (final item in outline)
            InkWell(
              onTap: () {
                final id = controller.currentDocId;
                if (id != null) onOpenDoc(id, anchor: item.anchor);
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: EdgeInsets.fromLTRB(4.0 + (item.level - 1) * 10, 5, 4, 5),
                child: Text(
                  item.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: item.level == 1 ? 12.5 : 11.5,
                      ),
                ),
              ),
            ),
        if (controller.currentDocId != null) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text('相关文档', style: Theme.of(context).textTheme.labelMedium),
          ),
          for (final id in controller.nav.related(controller.currentDocId!, k: 6))
            InkWell(
              onTap: () => onOpenDoc(id),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                child: Row(
                  children: [
                    Icon(Icons.subdirectory_arrow_right, size: 13, color: scheme.primary),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        controller.docs[id]?.title ?? id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
