import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/net/token_probe.dart';
import '../common/widgets.dart';

/// GitHub Token 设置区：状态、真实配额、填写/验证/清除、教程入口。
class TokenSection extends ConsumerStatefulWidget {
  const TokenSection({super.key});

  @override
  ConsumerState<TokenSection> createState() => _TokenSectionState();
}

class _TokenSectionState extends ConsumerState<TokenSection> {
  RateLimitInfo? _info;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() => _busy = true);
    final services = ref.read(servicesProvider);
    final info = await TokenProbe(services.githubDio).check();
    if (!mounted) return;
    setState(() {
      _info = info;
      _busy = false;
    });
  }

  Future<void> _edit() async {
    final services = ref.read(servicesProvider);
    final current = services.config.value.repo.token;
    final result = await showTokenDialog(context, savedToken: current);
    if (result == null || !mounted) return;

    await ref.read(configStoreProvider).update((c) => c.copyWith(repo: c.repo.copyWith(token: result)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.isEmpty ? '已清除 Token，回到匿名额度' : 'Token 已保存，立即生效')),
    );
    await _refresh();
  }

  Future<void> _clear() async {
    await ref.read(configStoreProvider).update((c) => c.copyWith(repo: c.repo.copyWith(token: '')));
    if (!mounted) return;
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(configStoreProvider).value;
    final scheme = Theme.of(context).colorScheme;
    final token = config.repo.token;
    final configured = token.trim().isNotEmpty;
    final info = _info;

    return SectionCard(
      title: 'GitHub Token（可选，强烈建议）',
      icon: Icons.key_rounded,
      trailing: IconButton(
        tooltip: '刷新额度',
        onPressed: _busy ? null : _refresh,
        icon: _busy
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.refresh, size: 18),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Row(
            children: [
              _Pill(
                text: configured ? '已配置 · ${maskToken(token)}' : '未配置 · 匿名',
                color: configured ? scheme.primaryContainer : scheme.surfaceContainerHighest,
                textColor: configured ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              if (info != null && info.ok)
                _Pill(
                  text: '剩余 ${info.remaining} / ${info.limit}',
                  color: info.exhausted
                      ? scheme.errorContainer
                      : (info.limit > 60 ? scheme.tertiaryContainer : scheme.surfaceContainerHighest),
                  textColor: info.exhausted
                      ? scheme.onErrorContainer
                      : (info.limit > 60 ? scheme.onTertiaryContainer : scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
        if (info != null && !info.ok)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '配额查询失败：${info.reason}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ),
        Text(
          '匿名调用 GitHub API 只有 60 次/小时，一次"拉全量文件树 + 预取几篇"就会耗尽；'
          '填一个只读 Token 后是 5000 次/小时。Token 只存在本地 data 目录，不会上传到任何服务器。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.6),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _edit,
              icon: Icon(configured ? Icons.edit_outlined : Icons.add_link, size: 18),
              label: Text(configured ? '更新 Token' : '填写 Token'),
            ),
            OutlinedButton.icon(
              onPressed: () => showTokenGuide(context),
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              label: const Text('怎么获取？看教程'),
            ),
            if (configured)
              TextButton(
                onPressed: _clear,
                child: const Text('清除'),
              ),
          ],
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.textColor});

  final String text;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: textColor, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 返回：null=取消；''=清除；非空=新 token。
Future<String?> showTokenDialog(BuildContext context, {required String savedToken}) {
  return showAdaptive<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TokenDialog(savedToken: savedToken),
  );
}

class _TokenDialog extends ConsumerStatefulWidget {
  const _TokenDialog({required this.savedToken});

  final String savedToken;

  @override
  ConsumerState<_TokenDialog> createState() => _TokenDialogState();
}

class _TokenDialogState extends ConsumerState<_TokenDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.savedToken);
  bool _obscure = true;
  bool _checking = false;
  String? _message;
  bool _messageOk = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final input = _controller.text.trim();
    if (input.isEmpty) {
      setState(() {
        _message = '留空保存等于清除 Token';
        _messageOk = false;
      });
      return;
    }
    setState(() {
      _checking = true;
      _message = null;
    });
    final services = ref.read(servicesProvider);
    final info = await TokenProbe(services.githubDio).check(token: input);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _messageOk = info.ok && info.limit > 60;
      _message = info.ok
          ? (_messageOk ? '有效 · 额度 ${info.remaining}/${info.limit}' : '可用，但仍是匿名档（60），请确认 token 没拼错')
          : '不可用：${info.reason}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('填写 GitHub Token', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              '只读即可，不要给写权限。生成步骤见"教程"。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
              decoration: InputDecoration(
                hintText: 'ghp_… 或 github_pat_…',
                prefixIcon: const Icon(Icons.key_outlined, size: 18),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: _obscure ? '显示' : '隐藏',
                      icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                    IconButton(
                      tooltip: '从剪贴板粘贴',
                      icon: const Icon(Icons.content_paste, size: 18),
                      onPressed: () async {
                        final data = await Clipboard.getData(Clipboard.kTextPlain);
                        final text = data?.text?.trim() ?? '';
                        if (text.isEmpty) return;
                        _controller.text = text;
                        setState(() {
                          _message = null;
                        });
                      },
                    ),
                  ],
                ),
              ),
              onChanged: (_) => setState(() {
                _message = null;
              }),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _checking ? null : _verify,
                  icon: _checking
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.verified_outlined, size: 18),
                  label: const Text('验证'),
                ),
                const SizedBox(width: 4),
                TextButton(
                  onPressed: () async {
                    await showTokenGuide(context);
                  },
                  child: const Text('查看教程'),
                ),
              ],
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: Text(
                  _message!,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: _messageOk ? scheme.primary : scheme.error,
                      ),
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (widget.savedToken.isNotEmpty)
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(''),
                    child: const Text('清除 Token'),
                  ),
                const Spacer(),
                TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 图文步骤教程。没有外链跳转依赖，所以给"复制链接"，用户自己粘到浏览器。
Future<void> showTokenGuide(BuildContext context) {
  return showAdaptive<void>(
    context: context,
    builder: (_) => const _TokenGuide(),
  );
}

class _TokenGuide extends StatelessWidget {
  const _TokenGuide();

  static const String _fineGrainedUrl = 'https://github.com/settings/personal-access-tokens/new';
  static const String _classicUrl = 'https://github.com/settings/tokens/new';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = Theme.of(context).textTheme.bodySmall!.copyWith(height: 1.7);
    final mono = body.copyWith(fontFamily: 'Consolas');

    Widget step(int n, String title, List<Widget> content) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                child: Text('$n', style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    ...content,
                  ],
                ),
              ),
            ],
          ),
        );

    Widget copyRow(String label, String value) => Row(
          children: [
            Expanded(child: SelectableText(value, style: mono.copyWith(color: scheme.primary))),
            IconButton(
              tooltip: '复制',
              icon: const Icon(Icons.copy, size: 16),
              onPressed: () => Clipboard.setData(ClipboardData(text: value)),
            ),
          ],
        );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.82),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: Row(
              children: [
                Icon(Icons.menu_book_rounded, color: scheme.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('如何生成只读 Token', style: Theme.of(context).textTheme.titleLarge)),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('推荐用「细粒度 Token」：可以只给"公开仓库只读"，泄露了也改不了东西。', style: body),
                  const SizedBox(height: 12),
                  step(1, '打开创建页面（需要先登录 GitHub）', [copyRow('', _fineGrainedUrl)]),
                  step(2, '填基本信息', [
                    Text('Token name：docharbor', style: mono),
                    Text('Expiration：90 days（到期重新生成）', style: mono),
                  ]),
                  step(3, '仓库访问权限', [
                    Text('Repository access → Public repositories (read-only)', style: mono),
                  ]),
                  step(4, '权限只留一个', [
                    Text('Repository permissions → Contents: Read-only', style: mono),
                    Text('（其余保持 No access）', style: body.copyWith(color: scheme.outline)),
                  ]),
                  step(5, '生成并复制', [
                    Text('点 Generate token，复制 ghp_… 或 github_pat_… 开头的串，粘到上面的输入框里点"验证"', style: body),
                  ]),
                  const SizedBox(height: 4),
                  Text('备用方案：经典 Token', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  copyRow('', _classicUrl),
                  Text('勾选 public_repo（只读公开仓库）即可，别勾 repo 的写权限、别勾 delete_repo。', style: body),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withOpacity(0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('安全提醒', style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: 4),
                        Text(
                          '· Token 只写在本机 便携版 data/docharbor/config.json，不上传、不写注册表\n'
                          '· 只给只读权限；不要用账号密码，GitHub 早已不支持\n'
                          '· 截图/日志分享前先点这里"清除 Token"，或把 ghp_ 开头的串打码\n'
                          '· 怀疑泄露：去 GitHub 同页面 Revoke 掉，再生成新的',
                          style: body,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('知道了')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
