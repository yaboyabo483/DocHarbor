import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/app/theme.dart';
import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/features/boot/repo_setup_page.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: DocTheme.build(Brightness.light, const UiConfig()),
          home: RepoSetupPage(onSubmit: (url) async {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('欢迎页：不内置仓库、给出输入与提示', (tester) async {
    await pump(tester);
    expect(find.textContaining('不内置任何仓库'), findsOneWidget);
    expect(find.text('打开资料库'), findsOneWidget);
    expect(find.textContaining('60 次/小时'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('地址非法时给出可读错误，不进入启动', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '这不是地址');
    await tester.tap(find.text('打开资料库'));
    await tester.pumpAndSettle();
    expect(find.textContaining('看不懂这个地址'), findsOneWidget);
  });

  testWidgets('合法地址会显示 owner/repo 预览', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'https://github.com/octocat/Hello-World.git');
    await tester.pump();
    expect(find.textContaining('将打开 octocat/Hello-World'), findsOneWidget);
  });
}
