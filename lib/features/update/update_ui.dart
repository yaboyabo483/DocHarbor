import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/app_version.dart';
import '../../core/io/download_service.dart';
import '../../core/update/update_service.dart';
import '../reader/markdown_view.dart';

String _humanBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// 发现新版本时的提示框：更新内容 + 应用内下载（复用加速节点）。
Future<void> showUpdateDialog(BuildContext context, AppRelease release) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(release: release),
  );
}

class _UpdateDialog extends ConsumerStatefulWidget {
  const _UpdateDialog({required this.release});

  final AppRelease release;

  @override
  ConsumerState<_UpdateDialog> createState() => _UpdateDialogState();
}

enum _Phase { info, downloading, done, failed }

class _UpdateDialogState extends ConsumerState<_UpdateDialog> {
  _Phase _phase = _Phase.info;
  int _received = 0;
  int _total = 0;
  String? _savedPath;
  String? _error;
  String _status = '准备下载…';

  Future<void> _download() async {
    final asset = widget.release.platformAsset;
    if (asset == null) {
      setState(() {
        _phase = _Phase.failed;
        _error = '这个版本没有当前平台的安装包';
      });
      return;
    }
    final svc = ref.read(downloadProvider);

    if (await svc.androidNeedsPermission()) {
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('需要存储权限'),
          content: const Text('Android 9 及以下保存安装包需要存储权限。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('去授权')),
          ],
        ),
      );
      if (go != true || !mounted) return;
      final granted = await svc.requestAndroidPermission();
      if (!granted) return;
    }

    setState(() {
      _phase = _Phase.downloading;
      _received = 0;
      _total = 0;
      _error = null;
      _status = '正在探测加速镜像…';
    });
    try {
      final path = await svc.downloadFromUrl(
        url: asset.url,
        apiUrl: asset.apiUrl,
        fileName: asset.name,
        expectedBytes: asset.size,
        onStatus: (text) {
          if (mounted) setState(() => _status = text);
        },
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _phase = _Phase.done;
        _savedPath = path;
      });
    } on DownloadPermissionRequired {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = '需要存储权限才能保存安装包';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final release = widget.release;
    final asset = release.platformAsset;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;

    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 14, 8),
              child: Row(
                children: [
                  Icon(Icons.system_update_rounded, color: scheme.primary, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('发现新版本 ${release.tag}', style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text(
                          '当前 ${AppVersion.current} → ${release.version}',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _phase == _Phase.downloading ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (release.body.trim().isEmpty)
                      Text('该版本没有填写更新说明', style: Theme.of(context).textTheme.bodySmall)
                    else
                      DocMarkdown(
                        markdown: release.body,
                        onTapLink: (text, href) {
                          if (href != null) Clipboard.setData(ClipboardData(text: href));
                        },
                        selectable: false,
                      ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.download_rounded, size: 16, color: scheme.outline),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              asset == null ? '没有当前平台的安装包' : '${asset.name} · ${_humanBytes(asset.size)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_phase == _Phase.downloading) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null,
                        minHeight: 6,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _total > 0 ? '$_status · ${_humanBytes(_received)} / ${_humanBytes(_total)}' : _status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                      ),
                    ],
                    if (_phase == _Phase.done && _savedPath != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        Platform.isAndroid ? '已保存到 $_savedPath，请在文件管理器中安装' : '已保存到 $_savedPath，解压后替换旧版本',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.primary),
                      ),
                    ],
                    if (_phase == _Phase.failed && _error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _phase == _Phase.downloading ? null : () => Navigator.of(context).pop(),
                    child: const Text('稍后'),
                  ),
                  const Spacer(),
                  if (asset == null && release.htmlUrl.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: release.htmlUrl));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('下载页链接已复制')),
                        );
                      },
                      child: const Text('复制下载页'),
                    ),
                  if (_phase == _Phase.done)
                    FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('关闭'))
                  else if (_phase == _Phase.downloading)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else
                    FilledButton.icon(
                      onPressed: asset == null ? null : _download,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(_phase == _Phase.failed ? '重试' : '下载更新'),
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
