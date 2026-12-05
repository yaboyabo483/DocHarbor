import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/repo_ref.dart';

/// 首次启动 / 未配置仓库时的欢迎页。
/// 产品刻意不内置任何"默认站"：用户粘一个仓库地址才开始，换库也是一句话的事。
class RepoSetupPage extends ConsumerStatefulWidget {
  const RepoSetupPage({super.key, required this.onSubmit});

  /// 返回解析出的仓库地址；由调用方负责保存并继续启动流程。
  final Future<void> Function(String url) onSubmit;

  @override
  ConsumerState<RepoSetupPage> createState() => _RepoSetupPageState();
}

class _RepoSetupPageState extends ConsumerState<RepoSetupPage> {
  final TextEditingController _url = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _url.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '先粘贴一个仓库地址');
      return;
    }
    final parsed = RepoRef.tryParse(raw);
    if (parsed == null || !parsed.isConfigured) {
      setState(() => _error = '看不懂这个地址，格式应为 https://github.com/作者/仓库');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    await widget.onSubmit(parsed.htmlUrl);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = RepoRef.tryParse(_url.text.trim());

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.sailing_rounded, color: scheme.primary, size: 30),
                      const SizedBox(width: 10),
                      Text('DocHarbor', style: Theme.of(context).textTheme.headlineSmall),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '一个把 GitHub 资料库读成书的小工具。\n不内置任何仓库——你给一个地址，它自己去把目录、正文和链接关系解析出来。',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.7,
                        ),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _url,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 13.5),
                    onSubmitted: (_) => _submit(),
                    onChanged: (_) => setState(() => _error = null),
                    decoration: InputDecoration(
                      labelText: 'GitHub 仓库地址',
                      hintText: 'https://github.com/<作者>/<仓库>',
                      prefixIcon: const Icon(Icons.link, size: 18),
                      helperText: preview != null && preview.isConfigured
                          ? '将打开 ${preview.fullName}'
                          : '也支持 owner/repo、结尾带 .git 的链接',
                      helperStyle: TextStyle(
                        color: preview != null && preview.isConfigured ? scheme.primary : scheme.outline,
                      ),
                      suffixIcon: IconButton(
                        tooltip: '从剪贴板粘贴',
                        icon: const Icon(Icons.content_paste, size: 18),
                        onPressed: () async {
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          final text = data?.text?.trim() ?? '';
                          if (text.isEmpty) return;
                          _url.text = text;
                          setState(() => _error = null);
                        },
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 6),
                    Text(_error!, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.error)),
                  ],
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _submit,
                      icon: _busy
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.arrow_forward_rounded, size: 18),
                      label: Text(_busy ? '正在打开…' : '打开资料库'),
                    ),
                  ),
                  const SizedBox(height: 26),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withOpacity(0.45),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('然后建议做两件事', style: Theme.of(context).textTheme.titleSmall),
                        const SizedBox(height: 6),
                        Text(
                          '1. 设置 → GitHub Token：匿名只有 60 次/小时，填个只读 Token 提到 5000，设置里有图文教程\n'
                          '2. 顶部节点芯片 → 立即测速：挑一个综合延迟最低的节点，国内访问会稳很多',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.7),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '仓库内容只读、只缓存到本机；不登录、不上传任何数据。',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 保存地址并继续启动：欢迎页与设置页共用。
///
/// 不要在这里持有 WidgetRef 跨 await：提交后 BootGate 会立刻把 Navigator 换成
/// 首启欢迎页，原来的 RepoSetupPage 会被 dispose。先取出 services 再逐步 await。
Future<void> applyRepoUrl(WidgetRef ref, String url) async {
  final services = ref.read(servicesProvider);
  await services.config.update((c) {
    final saved = <String>[...c.repo.saved];
    if (!saved.contains(url)) saved.add(url);
    return c.copyWith(repo: c.repo.copyWith(url: url, saved: saved));
  });
  await services.controller.reloadWithConfig();
}
