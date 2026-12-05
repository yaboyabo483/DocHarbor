import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/boot/orchestrator.dart';
import '../../core/io/download_service.dart';
import '../../core/parse/file_kind.dart';
import '../../core/parse/html_inline.dart';
import '../../domain/models/tree_snapshot.dart';
import '../common/widgets.dart';
import 'markdown_view.dart';

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

IconData _iconFor(FileKind kind) => switch (kind) {
      FileKind.markdown => Icons.article_outlined,
      FileKind.image => Icons.image_outlined,
      FileKind.text => Icons.code_rounded,
      FileKind.binary => Icons.insert_drive_file_outlined,
    };

/// 目录文件列表：严格/宽容模式共用的文件入口，也是"无 README 目录"的阅读页。
class FolderView extends ConsumerStatefulWidget {
  const FolderView({super.key, required this.path});

  final String path;

  @override
  ConsumerState<FolderView> createState() => _FolderViewState();
}

class _FolderViewState extends ConsumerState<FolderView> {
  final Set<String> _selected = {};
  bool _selecting = false;

  @override
  void didUpdateWidget(covariant FolderView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _selected.clear();
      _selecting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(controllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final dirs = controller.folderDirs(widget.path);
    final files = controller.folderFiles(widget.path);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 16, 8),
          child: Row(
            children: [
              Icon(Icons.folder_open_rounded, color: scheme.primary, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(controller.folderTitle(widget.path), style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(
                      widget.path.isEmpty ? '仓库根目录 · ${files.length} 个文件' : '${widget.path} · ${files.length} 个文件',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                    ),
                  ],
                ),
              ),
              if (widget.path.isNotEmpty)
                IconButton(
                  tooltip: '上一级',
                  onPressed: () {
                    final i = widget.path.lastIndexOf('/');
                    controller.openFolder(i < 0 ? '' : widget.path.substring(0, i));
                  },
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
              IconButton(
                tooltip: _selecting ? '取消选择' : '批量选择',
                onPressed: () => setState(() {
                  _selecting = !_selecting;
                  if (!_selecting) _selected.clear();
                }),
                icon: Icon(_selecting ? Icons.close : Icons.checklist_rounded),
              ),
              IconButton(
                tooltip: '下载全部（含子目录）',
                onPressed: files.isEmpty && controller.folderFilesRecursive(widget.path).isEmpty
                    ? null
                    : () => _downloadAll(),
                icon: const Icon(Icons.download_for_offline_outlined),
              ),
            ],
          ),
        ),
        if (_selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Text('已选 ${_selected.length}', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => setState(() {
                    if (_selected.length == files.length) {
                      _selected.clear();
                    } else {
                      _selected
                        ..clear()
                        ..addAll(files.map((e) => e.path));
                    }
                  }),
                  child: Text(_selected.length == files.length && files.isNotEmpty ? '取消全选' : '全选'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _selected.isEmpty
                      ? null
                      : () {
                          final entries = files.where((e) => _selected.contains(e.path)).toList();
                          _download(entries);
                        },
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('下载选中'),
                ),
              ],
            ),
          ),
        Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
        Expanded(
          child: (dirs.isEmpty && files.isEmpty)
              ? const EmptyState(icon: Icons.folder_off_outlined, title: '这个目录是空的')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                  children: [
                    for (final d in dirs)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.folder_outlined, size: 20),
                        title: Text(controller.folderTitle(d), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          d,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () => controller.openFolder(d),
                      ),
                    for (final f in files) _fileTile(context, controller, f),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _fileTile(BuildContext context, RepoController controller, TreeEntry f) {
    final scheme = Theme.of(context).colorScheme;
    final kind = FileKinds.of(f.path, size: f.size);
    final selected = _selected.contains(f.path);
    return ListTile(
      dense: true,
      leading: _selecting
          ? Checkbox(
              value: selected,
              onChanged: (_) => setState(() {
                if (!_selected.remove(f.path)) _selected.add(f.path);
              }),
            )
          : Icon(_iconFor(kind), size: 20, color: scheme.onSurfaceVariant),
      title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${FileKinds.label(kind)} · ${_size(f.size)}',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
      ),
      trailing: IconButton(
        tooltip: '下载到本地',
        icon: const Icon(Icons.download_rounded, size: 18),
        onPressed: () => _download([f]),
      ),
      onTap: _selecting
          ? () => setState(() {
                if (!_selected.remove(f.path)) _selected.add(f.path);
              })
          : () => controller.openFile(f),
    );
  }

  Future<void> _download(List<TreeEntry> entries) async {
    if (entries.isEmpty) return;
    await downloadEntries(context, ref, entries);
  }

  Future<void> _downloadAll() async {
    final controller = ref.read(controllerProvider);
    final all = controller.folderFilesRecursive(widget.path);
    if (all.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('下载全部文件'),
        content: Text('共 ${all.length} 个文件（含子目录），保存到 ${ref.read(downloadProvider).displayDir}。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('开始下载')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await downloadEntries(context, ref, all);
  }
}

/// 文本/图片/Markdown/二进制文件的统一查看页。
class FileView extends ConsumerWidget {
  const FileView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(controllerProvider);
    final file = controller.currentFile;
    final scheme = Theme.of(context).colorScheme;
    if (file == null) return const SizedBox.shrink();

    final kind = controller.currentFileKind;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 16, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回目录',
                onPressed: () => controller.openFolder(file.dir),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Icon(_iconFor(kind), color: scheme.primary, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(
                      '${file.path} · ${_size(file.size)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '复制路径',
                onPressed: () => Clipboard.setData(ClipboardData(text: file.path)),
                icon: const Icon(Icons.link_rounded, size: 18),
              ),
              FilledButton.tonalIcon(
                onPressed: () => downloadEntries(context, ref, [file]),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('下载'),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
        Expanded(child: _body(context, ref, controller, file, kind)),
      ],
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, RepoController controller, TreeEntry file, FileKind kind) {
    final scheme = Theme.of(context).colorScheme;
    if (controller.loadingFile) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }
    if (controller.fileError != null) {
      return ErrorState(
        message: '打不开这个文件',
        detail: controller.fileError as String,
        onRetry: () => controller.openFile(file),
        secondaryLabel: '下载到本地',
        onSecondary: () => downloadEntries(context, ref, [file]),
      );
    }
    if (kind == FileKind.binary) {
      return EmptyState(
        icon: Icons.insert_drive_file_outlined,
        title: '暂不支持浏览该文件',
        subtitle: '点击下载到本地查看',
        action: FilledButton.icon(
          onPressed: () => downloadEntries(context, ref, [file]),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('下载到本地'),
        ),
      );
    }
    if (kind == FileKind.image) {
      final bytes = controller.fileBytes;
      if (bytes == null) return const EmptyState(icon: Icons.broken_image_outlined, title: '图片加载失败');
      return InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Image.memory(bytes, fit: BoxFit.contain),
          ),
        ),
      );
    }
    if (kind == FileKind.markdown) {
      final blocks = controller.fileBlocks;
      if (blocks.isEmpty) return const EmptyState(icon: Icons.article_outlined, title: '空文件');
      return ListView.builder(
        cacheExtent: 2400,
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 32),
        itemCount: blocks.length,
        itemBuilder: (context, i) {
          final block = blocks[i];
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: DocMarkdown(
              markdown: _prepareImageLinks(ref, file.path, htmlToMarkdown(block.source)),
              onTapLink: (text, href) {
                if (href != null) controller.openLinkFromFile(file, href);
              },
              onImageTap: (url) => _zoomImage(context, ref, url),
              selectable: !Platform.isAndroid,
            ),
          );
        },
      );
    }
    final text = controller.fileText;
    if (text == null || text.isEmpty) return const EmptyState(icon: Icons.code_off_rounded, title: '空文件');
    return _CodeView(text: text, color: scheme);
  }

  String _prepareImageLinks(WidgetRef ref, String fromPath, String source) {
    final controller = ref.read(controllerProvider);
    return source.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\((\S+?)(\s+"[^"]*")?\)'),
      (m) {
        final href = m.group(2)!;
        if (href.startsWith('data:')) return m.group(0)!;
        final absolute = controller.imageUrlFrom(fromPath, href);
        if (absolute == null) return m.group(0)!;
        return '![${m.group(1)}]($absolute${m.group(3) ?? ''})';
      },
    );
  }

  Future<void> _zoomImage(BuildContext context, WidgetRef ref, String url) async {
    final data = await ref.read(mediaCacheProvider).bytes(url);
    if (!context.mounted || data == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(20),
        backgroundColor: Colors.transparent,
        child: GestureDetector(
          onTap: () => Navigator.of(ctx).pop(),
          child: InteractiveViewer(
            maxScale: 5,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.memory(data, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }
}

class _CodeView extends StatelessWidget {
  const _CodeView({required this.text, required this.color});

  final String text;
  final ColorScheme color;

  @override
  Widget build(BuildContext context) {
    final all = text.split('\n');
    final truncated = all.length > 20000;
    final visible = truncated ? all.take(20000).toList() : all;
    final body = visible.join('\n');
    final numbers = List.generate(visible.length, (i) => '${i + 1}').join('\n');
    final style = TextStyle(
      fontFamily: 'Consolas',
      fontFamilyFallback: const ['Menlo', 'monospace'],
      fontSize: 12.5,
      height: 1.55,
      color: color.onSurface,
    );
    return Scrollbar(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 12, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: color.outlineVariant.withValues(alpha: 0.5))),
                  ),
                  child: Text(
                    numbers,
                    textAlign: TextAlign.right,
                    style: style.copyWith(color: color.outline, fontSize: 11.5),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: SelectableText(body, style: style)),
              ],
            ),
            if (truncated) ...[
              const SizedBox(height: 16),
              Text(
                '文件过大，仅显示前 20000 行；完整内容请下载查看。',
                style: TextStyle(color: color.outline, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 统一的下载入口：权限、进度、结果提示都在这里处理。
Future<void> downloadEntries(BuildContext context, WidgetRef ref, List<TreeEntry> entries) async {
  if (entries.isEmpty) return;
  final svc = ref.read(downloadProvider);
  final controller = ref.read(controllerProvider);

  if (await svc.androidNeedsPermission()) {
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('需要存储权限'),
        content: const Text('Android 9 及以下保存到公共下载目录需要存储权限。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('去授权')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    final granted = await svc.requestAndroidPermission();
    if (!granted) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('未授予存储权限')));
      }
      return;
    }
  }

  if (!context.mounted) return;
  final total = entries.length;
  final progress = ValueNotifier<({int done, int total, String name, int received, int totalBytes})>(
    (done: 0, total: total, name: '', received: 0, totalBytes: 0),
  );
  final status = ValueNotifier<String>('准备下载…');
  BuildContext? dialogCtx;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      dialogCtx = ctx;
      return AlertDialog(
        title: const Text('正在下载'),
        content: SizedBox(
          width: 320,
          child: ValueListenableBuilder<({int done, int total, String name, int received, int totalBytes})>(
            valueListenable: progress,
            builder: (context, value, _) {
              final ratio = value.totalBytes > 0
                  ? (value.received / value.totalBytes).clamp(0.0, 1.0)
                  : (value.total <= 0 ? null : value.done / value.total);
              final detail = value.totalBytes > 0
                  ? '${_size(value.received)} / ${_size(value.totalBytes)}'
                  : '';
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: ratio, minHeight: 6),
                  const SizedBox(height: 10),
                  Text(
                    value.name.isEmpty ? '${value.done} / ${value.total}' : '${value.done} / ${value.total} · ${value.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  if (detail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(detail, style: Theme.of(context).textTheme.labelSmall),
                    ),
                  ValueListenableBuilder<String>(
                    valueListenable: status,
                    builder: (context, text, _) => Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.outline),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
  ));
  // 等对话框真正建出来再开始下载，避免瞬时失败时拿不到 dialogCtx。
  await WidgetsBinding.instance.endOfFrame;

  late final DownloadBatchResult result;
  try {
    result = await svc.downloadMany(
      repo: controller.repoRef,
      ref: controller.ref,
      entries: entries,
      onProgress: (done, total, name) => progress.value = (
        done: done,
        total: total,
        name: name,
        received: progress.value.received,
        totalBytes: progress.value.totalBytes,
      ),
      onBytes: (received, totalBytes) => progress.value = (
        done: progress.value.done,
        total: progress.value.total,
        name: progress.value.name,
        received: received,
        totalBytes: totalBytes,
      ),
      onStatus: (text) => status.value = text,
    );
  } on DownloadPermissionRequired {
    if (dialogCtx?.mounted == true) Navigator.of(dialogCtx!).pop();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('需要存储权限才能保存')));
    }
    return;
  } catch (e) {
    if (dialogCtx?.mounted == true) Navigator.of(dialogCtx!).pop();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('下载失败：$e')));
    }
    return;
  }

  if (dialogCtx?.mounted == true) Navigator.of(dialogCtx!).pop();
  if (!context.mounted) return;
  final msg = result.failed == 0
      ? '已保存 ${result.saved} 个文件到 ${svc.displayDir}'
      : '已保存 ${result.saved} 个，失败 ${result.failed} 个';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}
