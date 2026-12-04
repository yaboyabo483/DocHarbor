import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../common/widgets.dart';

/// 首启第三步：GitHub Token。
///
/// 匿名只有 60 次/小时，而首次解析要连续拉树/正文/图片，很容易在第一步就被限流；
/// 所以把它放进首启流程，并把图文教程做成页内展开（BootGate 在 Navigator 之上，
/// 这里不能依赖 showDialog，否则教程按钮会拿不到 Overlay）。
class TokenStepPage extends ConsumerStatefulWidget {
  const TokenStepPage({super.key, required this.onDone, required this.onBack});

  /// 返回 trim 后的 token；空串表示跳过 / 匿名。
  final Future<void> Function(String token) onDone;

  /// 回到上一步（测速）。
  final VoidCallback onBack;

  @override
  ConsumerState<TokenStepPage> createState() => _TokenStepPageState();
}

class _TokenStepPageState extends ConsumerState<TokenStepPage> {
  late final TextEditingController _controller;
  bool _obscure = true;
  bool _showGuide = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: ref.read(configStoreProvider).value.repo.token);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finish(String token) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onDone(token.trim());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: _showGuide
            ? _GuideView(onBack: () => setState(() => _showGuide = false))
            : _buildForm(context),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: FadeSlideIn(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: '上一步',
                      onPressed: _busy ? null : widget.onBack,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.key_rounded, color: scheme.onPrimaryContainer, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('DocHarbor', style: Theme.of(context).textTheme.headlineSmall),
                        Text(
                          '第 3 步 / 共 4 步',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text('GitHub Token', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  '匿名调用 GitHub API 只有 60 次/小时，首次解析目录会连续发不少请求，很容易在第一步就被限流。\n'
                  '填一个只读 Token 后是 5000 次/小时，解析一次就能通过。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.7,
                      ),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _controller,
                  obscureText: _obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 13.5),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'GitHub Token（可留空）',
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
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '只读权限即可，不要给写权限；Token 只存在本机 data 目录，不会上传。',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.outline),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _finish(_controller.text),
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: Text(_controller.text.trim().isEmpty ? '继续（匿名）' : '保存并继续'),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() => _showGuide = true),
                      icon: const Icon(Icons.menu_book_outlined, size: 18),
                      label: const Text('查看图文教程'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _finish(''),
                      child: const Text('跳过，稍后再说'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 页内教程：不依赖 Navigator，BootGate 覆盖根导航时也能正常显示。
class _GuideView extends StatelessWidget {
  const _GuideView({required this.onBack});

  final VoidCallback onBack;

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

    Widget copyRow(String value) => Row(
          children: [
            Expanded(child: SelectableText(value, style: mono.copyWith(color: scheme.primary))),
            IconButton(
              tooltip: '复制',
              icon: const Icon(Icons.copy, size: 16),
              onPressed: () => Clipboard.setData(ClipboardData(text: value)),
            ),
          ],
        );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '返回填写',
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.menu_book_rounded, color: scheme.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text('如何生成只读 Token', style: Theme.of(context).textTheme.titleLarge)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('推荐用「细粒度 Token」：可以只给"公开仓库只读"，泄露了也改不了东西。', style: body),
                    const SizedBox(height: 12),
                    step(1, '打开创建页面（需要先登录 GitHub）', [copyRow(_fineGrainedUrl)]),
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
                      Text('点 Generate token，复制 ghp_… 或 github_pat_… 开头的串，粘回上一页的输入框。', style: body),
                    ]),
                    const SizedBox(height: 4),
                    Text('备用方案：经典 Token', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    copyRow(_classicUrl),
                    Text('勾选 public_repo（只读公开仓库）即可，别勾 repo 的写权限、别勾 delete_repo。', style: body),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '· Token 只写在本机 data/docharbor/config.json，不上传、不写注册表\n'
                        '· 只给只读权限；不要用账号密码，GitHub 早已不支持\n'
                        '· 怀疑泄露：去 GitHub 同页面 Revoke 掉，再生成新的',
                        style: body,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: OutlinedButton.icon(
                        onPressed: onBack,
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('返回填写 Token'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
