import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/app/theme.dart';
import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/core/parse/html_inline.dart';
import 'package:docharbor/features/common/widgets.dart';
import 'package:docharbor/features/reader/markdown_view.dart';

/// 运行时冒烟：主题构建 + 通用组件 + markdown 渲染（含代码块与冻结首列表格）。
/// 这些是 analyze 查不出、只有真跑才会炸的部分（ThemeData 断言、MarkdownBody 兼容性）。
void main() {
  testWidgets('主题与通用组件能构建', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final theme = DocTheme.build(Brightness.light, const UiConfig());
    expect(theme.colorScheme.brightness, Brightness.light);
    expect(theme.textTheme.bodyMedium?.height, 1.75);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const SizedBox(height: 240, child: SkeletonList(rows: 5)),
                const EmptyState(icon: Icons.auto_stories_outlined, title: '空态标题', subtitle: '副标题'),
                const ErrorState(message: '出错了', detail: '细节'),
                SectionCard(
                  title: '分组',
                  icon: Icons.bolt,
                  children: const [QualityBadge(label: '疑似占位', saturation: 0.6)],
                ),
                const FadeSlideIn(child: Text('淡入内容')),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('空态标题'), findsOneWidget);
    expect(find.text('出错了'), findsOneWidget);
    expect(find.text('分组'), findsOneWidget);
    expect(find.text('疑似占位'), findsOneWidget);
    expect(find.text('淡入内容'), findsOneWidget);
  });

  testWidgets('markdown 渲染：标题/代码块/表格/相对链接', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const md = '''
## 概述

正文第一段，含 `行内代码` 与 [相对链接](./other.md)。

```dart
void main() => print('hi');
```

| 项目 | 说明 | 备注 |
| --- | --- | --- |
| 甲 | 第一条 | 无 |
| 乙 | 第二条 | 有 |

> 引用块
''';

    String? tapped;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: DocTheme.build(Brightness.light, const UiConfig()),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DocMarkdown(markdown: md, onTapLink: (text, href) => tapped = href),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('概述'), findsWidgets);
    expect(find.textContaining('正文第一段'), findsOneWidget);
    // 代码块文字整块渲染
    expect(find.textContaining("print('hi')"), findsOneWidget);
    // 冻结首列表格：表头与首列都应存在
    expect(find.text('项目'), findsOneWidget);
    expect(find.text('甲'), findsOneWidget);
    expect(find.text('乙'), findsOneWidget);
    expect(find.textContaining('引用块'), findsOneWidget);

    // 无图片时不应触碰 MediaCache，未产生异常即为通过
    expect(tester.takeException(), isNull);
    expect(tapped, isNull);
  });

  testWidgets('内联 <strong> 会被渲染成真正的粗体', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final md = htmlToMarkdown('前<strong>加粗字</strong>后');
    expect(md, '前**加粗字**后');

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: DocTheme.build(Brightness.light, const UiConfig()),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DocMarkdown(markdown: md, onTapLink: (text, href) {}, selectable: false),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var bold = false;
    final dump = StringBuffer();
    void walk(InlineSpan span, int depth) {
      final pad = '  ' * depth;
      if (span is TextSpan) {
        dump.writeln('$pad text=${span.text} weight=${span.style?.fontWeight} kids=${span.children?.length ?? 0}');
        for (final c in span.children ?? const <InlineSpan>[]) {
          walk(c, depth + 1);
        }
      } else {
        dump.writeln('$pad ${span.runtimeType}');
      }
    }

    bool hasBold(InlineSpan span) {
      if (span is! TextSpan) return false;
      final style = span.style;
      if (style?.fontWeight == FontWeight.bold && span.toPlainText().contains('加粗字')) {
        return true;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        if (hasBold(child)) return true;
      }
      return false;
    }

    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      walk(rich.text, 0);
      if (hasBold(rich.text)) bold = true;
    }
    expect(bold, isTrue, reason: 'span 树：\n$dump');
    expect(tester.takeException(), isNull);
  });
}
