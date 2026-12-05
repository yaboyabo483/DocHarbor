import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:markdown/markdown.dart' as md;

import '../../app/providers.dart';
import '../../app/theme.dart';

/// 单块 markdown 渲染：代码块带复制按钮，表格首列冻结 + 横向滚动。
class DocMarkdown extends StatelessWidget {
  const DocMarkdown({
    super.key,
    required this.markdown,
    required this.onTapLink,
    this.baseStyle,
    this.onImageTap,
    this.selectable = true,
  });

  final String markdown;
  final void Function(String text, String? href) onTapLink;
  final TextStyle? baseStyle;
  final void Function(String url)? onImageTap;

  /// 关闭可选中有两个用途：测试里能直接检查 RichText 的 span，以及性能极差设备上的降级。
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = baseStyle ?? DocTheme.bodyReading(context);

    final style = MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: text,
      h1: text.copyWith(fontSize: 26, height: 1.35, fontWeight: FontWeight.w700),
      h2: text.copyWith(fontSize: 21, height: 1.4, fontWeight: FontWeight.w700),
      h3: text.copyWith(fontSize: 18, height: 1.45, fontWeight: FontWeight.w600),
      h4: text.copyWith(fontSize: 16.5, fontWeight: FontWeight.w600),
      a: text.copyWith(color: scheme.primary, decoration: TextDecoration.underline, decorationColor: scheme.primary),
      code: TextStyle(
        fontFamily: DocTheme.monoFamily,
        fontFamilyFallback: DocTheme.monoFallback,
        fontSize: 13.5,
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        color: scheme.onSurface,
      ),
      blockquote: text.copyWith(color: scheme.onSurfaceVariant),
      blockquoteDecoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(left: BorderSide(color: scheme.primary.withValues(alpha: 0.6), width: 3)),
        borderRadius: BorderRadius.circular(8),
      ),
      blockSpacing: 14,
      listBullet: text,
      listIndent: 22,
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant, width: 1)),
      ),
    );

    return MarkdownBody(
      data: markdown,
      selectable: selectable,
      styleSheet: style,
      onTapLink: (label, href, title) => onTapLink(label, href),
      sizedImageBuilder: (config) => _DocImage(uri: config.uri.toString(), onTap: onImageTap),
      builders: {
        'pre': _CodeBlockBuilder(),
        'table': _TableBuilder(),
      },
      shrinkWrap: true,
      fitContent: true,
    );
  }
}

/// 图片一律经 MediaCache 走 Dio（因此命中 §四 的域名覆盖），
/// 不用 Image.network —— 它自带 HttpClient，绕得过我们的 Adapter，也就绕过了加速。
class _DocImage extends ConsumerStatefulWidget {
  const _DocImage({required this.uri, this.onTap});

  final String uri;
  final void Function(String url)? onTap;

  @override
  ConsumerState<_DocImage> createState() => _DocImageState();
}

class _DocImageState extends ConsumerState<_DocImage> {
  late Future<Uint8List?> _future;

  /// 固定图片高度：占位、加载失败和成功都占同一块空间，滚动时页面不会因为
  /// 图片从 160px 占位变成真实高度（或 96px 失败态）而整体上跳。
  static const double _imageHeight = 220;

  bool get _isBadge {
    final uri = Uri.tryParse(widget.uri);
    final host = uri?.host.toLowerCase() ?? '';
    final path = uri?.path.toLowerCase() ?? widget.uri.toLowerCase();
    return host.contains('shields.io') ||
        host.contains('badge.fury.io') ||
        host.contains('travis-ci') ||
        path.endsWith('.svg');
  }

  @override
  void initState() {
    super.initState();
    // Future 必须缓存：每次 rebuild 新建 FutureBuilder 会先回到占位，
    // 长文里的图片会让页面高度反复变化，滚动时一直往上跳。
    _future = ref.read(mediaCacheProvider).bytes(widget.uri);
  }

  @override
  void didUpdateWidget(covariant _DocImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) {
      _future = ref.read(mediaCacheProvider).bytes(widget.uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onTap = widget.onTap;

    // 徽章是 SVG，Flutter 的 Image.memory 解不了；保留一条很窄的占位，
    // 避免把整篇正文的排版撑开。
    if (_isBadge) return const SizedBox(height: 14);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SizedBox(
        height: _imageHeight,
        width: double.infinity,
        child: FutureBuilder<Uint8List?>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text('加载图片…', style: Theme.of(context).textTheme.labelSmall),
              );
            }
            final data = snapshot.data;
            if (data == null) {
              return Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.broken_image_outlined, size: 16, color: scheme.outline),
                    const SizedBox(width: 6),
                    Text('图片加载失败', style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              );
            }
            return GestureDetector(
              onTap: onTap == null ? null : () => onTap(widget.uri),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(data, fit: BoxFit.contain, height: _imageHeight),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    return _CodeBlock(code: element.textContent.trimRight());
  }
}

class _CodeBlock extends StatefulWidget {
  const _CodeBlock({required this.code});

  final String code;

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Stack(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 12, 52, 12),
            child: Text(
              widget.code,
              style: TextStyle(
                fontFamily: DocTheme.monoFamily,
                fontFamilyFallback: DocTheme.monoFallback,
                fontSize: 13,
                height: 1.55,
                color: scheme.onSurface,
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton(
              tooltip: _copied ? '已复制' : '复制代码',
              iconSize: 16,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: widget.code));
                if (!mounted) return;
                setState(() => _copied = true);
                await Future<void>.delayed(const Duration(milliseconds: 1400));
                if (mounted) setState(() => _copied = false);
              },
              icon: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

/// 首列冻结：左列定宽不横滚，右侧剩余列横向滚动，行高固定保证对齐。
class _TableBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final header = <String>[];
    final rows = <List<String>>[];
    for (final section in element.children ?? const <md.Node>[]) {
      if (section is! md.Element) continue;
      for (final tr in section.children ?? const <md.Node>[]) {
        if (tr is! md.Element || tr.tag != 'tr') continue;
        final cells = <String>[];
        for (final cell in tr.children ?? const <md.Node>[]) {
          if (cell is md.Element) cells.add(cell.textContent.trim());
        }
        if (cells.isEmpty) continue;
        if (section.tag == 'thead' && header.isEmpty) {
          header.addAll(cells);
        } else {
          rows.add(cells);
        }
      }
    }
    if (header.isEmpty && rows.isEmpty) return null;
    return _FrozenTable(header: header.isEmpty ? rows.first : header, rows: header.isEmpty ? rows.skip(1).toList() : rows);
  }
}

class _FrozenTable extends StatelessWidget {
  const _FrozenTable({required this.header, required this.rows});

  final List<String> header;
  final List<List<String>> rows;

  static const double _rowHeight = 38;
  static const double _firstColWidth = 132;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall!;

    Widget cell(String text, {required bool head, required double width}) => Container(
          width: width,
          height: _rowHeight,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: head ? scheme.surfaceContainerHighest.withValues(alpha: 0.45) : null,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35))),
          ),
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(fontWeight: head ? FontWeight.w700 : FontWeight.w400),
          ),
        );

    final restWidth = 140.0;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              cell(header.isEmpty ? '' : header.first, head: true, width: _firstColWidth),
              for (final r in rows) cell(r.isEmpty ? '' : r.first, head: false, width: _firstColWidth),
            ],
          ),
          VerticalDivider(width: 0.6, color: scheme.outlineVariant),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [for (var i = 1; i < header.length; i++) cell(header[i], head: true, width: restWidth)]),
                  for (final r in rows)
                    Row(
                      children: [
                        for (var i = 1; i < (r.length > header.length ? r.length : header.length); i++)
                          cell(i < r.length ? r[i] : '', head: false, width: restWidth),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
