import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/parse/nav_build.dart';
import '../../domain/models/quality.dart';
import '../common/widgets.dart';

class TreePanel extends ConsumerStatefulWidget {
  const TreePanel({super.key, required this.onOpenDoc});

  final void Function(String id, {String? anchor}) onOpenDoc;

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
      // 首屏默认展开根与首页所在层，避免进去只看到一个"资料库"
      for (final n in controller.repoTree.roots.take(6)) {
        if (!n.isDoc) _expanded.add(n.path);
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
                          '${controller.docCount} 篇',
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
                    final isCurrent = node.isDoc && node.path == controller.currentDocId;
                    final doc = node.doc;
                    final saturation = doc == null ? 1.0 : doc.qualityScore.clamp(0.45, 1.0);
                    return _TreeTile(
                      name: node.name,
                      depth: row.depth,
                      isDoc: node.isDoc,
                      hasChildren: node.children.isNotEmpty,
                      expanded: _expanded.contains(node.path),
                      current: isCurrent,
                      saturation: saturation,
                      badge: doc != null && config.ui.qualityBadges && doc.quality.needsBadge ? doc.quality.label : null,
                      onTap: () {
                        if (node.isDoc) {
                          widget.onOpenDoc(node.path);
                        } else {
                          setState(() {
                            if (!_expanded.remove(node.path)) _expanded.add(node.path);
                          });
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
      if (!n.isDoc && expanded.contains(n.path)) {
        out.addAll(_flatten(n.children, expanded, depth + 1));
      }
    }
    return out;
  }
}

class _TreeTile extends StatelessWidget {
  const _TreeTile({
    required this.name,
    required this.depth,
    required this.isDoc,
    required this.hasChildren,
    required this.expanded,
    required this.current,
    required this.saturation,
    required this.onTap,
    this.badge,
  });

  final String name;
  final int depth;
  final bool isDoc;
  final bool hasChildren;
  final bool expanded;
  final bool current;
  final double saturation;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: EdgeInsets.fromLTRB(6.0 + depth * 14, 8, 8, 8),
        decoration: BoxDecoration(
          color: current ? scheme.primaryContainer.withValues(alpha: 0.55) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              child: isDoc
                  ? Icon(Icons.article_outlined, size: 15, color: scheme.outline)
                  : (hasChildren
                      ? Icon(
                          expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                          size: 17,
                          color: scheme.outline,
                        )
                      : const SizedBox.shrink()),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: (isDoc ? scheme.onSurface : scheme.onSurfaceVariant).withValues(alpha: saturation),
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
