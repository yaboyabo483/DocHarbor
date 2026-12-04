import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/app/theme.dart';
import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/features/settings/token_section.dart';

/// 只渲染、不点"验证"（那会走网络）。目的是把 Material/布局问题挡在发版前。
void main() {
  Widget host(void Function(BuildContext) onPressed) => MaterialApp(
        theme: DocTheme.build(Brightness.light, const UiConfig()),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => onPressed(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

  testWidgets('Token 教程可以打开并展示关键步骤', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(host((context) => showTokenGuide(context)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('如何生成只读 Token'), findsOneWidget);
    expect(find.textContaining('Contents: Read-only'), findsOneWidget);
    expect(find.textContaining('personal-access-tokens/new'), findsOneWidget);
    expect(find.text('安全提醒'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Token 输入框能打开、能切换明文、能取消', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        child: host((context) => showTokenDialog(context, savedToken: 'ghp_abcdefghijklmnop')),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('填写 GitHub Token'), findsOneWidget);
    expect(find.text('验证'), findsWidgets);
    expect(find.text('清除 Token'), findsOneWidget);

    // 默认密文 → 点眼睛后明文
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.obscureText, isTrue);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isFalse);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('填写 GitHub Token'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
