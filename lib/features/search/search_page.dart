import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../common/widgets.dart';
import 'search_state.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.onOpenDoc});

  /// 由 ShellPage 注入：切回阅读标签并打开文档。
  final void Function(String id, {String? searchText})? onOpenDoc;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: ref.read(searchMemoryProvider).query);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run(String query) async {
    final memory = ref.read(searchMemoryProvider);
    final q = query.trim();
    memory.setQuery(q);
    if (q.isEmpty) return;
    memory.startSearch();
    final controller = ref.read(controllerProvider);
    final hits = await controller.search(q);
    if (!mounted) return;
    memory.finishSearch(hits, ftsReady: ref.read(servicesProvider).store.ftsReady);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final memory = ref.watch(searchMemoryProvider);
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: false,
            textInputAction: TextInputAction.search,
            onSubmitted: _run,
            decoration: InputDecoration(
              hintText: '搜索标题与正文（支持离线）',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: memory.query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _controller.clear();
                        ref.read(searchMemoryProvider).clear();
                      },
                    ),
            ),
            onChanged: (v) => ref.read(searchMemoryProvider).setQuery(v),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(memory.fts ? Icons.bolt_rounded : Icons.info_outline, size: 13, color: scheme.outline),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  memory.fts ? 'SQLite FTS5 全文索引 · 断网也能搜' : 'FTS5 不可用，已降级为 LIKE 扫描',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                ),
              ),
              Text('${controller.cachedDocCount} 篇已缓存', style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: memory.searching
                ? const SkeletonList(rows: 6)
                : memory.hits.isEmpty
                    ? EmptyState(
                        icon: Icons.manage_search_rounded,
                        title: memory.query.isEmpty ? '输入关键词开始搜索' : '没有找到相关内容',
                        subtitle: memory.query.isEmpty
                            ? '先读几篇，正文会自动进索引'
                            : '试试更短的词，或先保存离线副本',
                      )
                    : ListView.separated(
                        itemCount: memory.hits.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.4),
                        ),
                        itemBuilder: (context, i) {
                          final hit = memory.hits[i];
                          final title = controller.docs[hit.docId]?.title ?? hit.title;
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              hit.snippet,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            trailing: Text(
                              hit.docId.isEmpty ? '首页' : hit.docId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                            ),
                            onTap: () {
                              final open = widget.onOpenDoc;
                              if (open != null) {
                                open(hit.docId, searchText: memory.query);
                              } else {
                                context.go(
                                  '/doc?id=${Uri.encodeQueryComponent(hit.docId)}'
                                  '${memory.query.trim().isEmpty ? '' : '&q=${Uri.encodeQueryComponent(memory.query)}'}',
                                );
                              }
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
