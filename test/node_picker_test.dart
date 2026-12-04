import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:docharbor/app/app.dart';
import 'package:docharbor/app/theme.dart';
import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/domain/models/speed_record.dart';
import 'package:docharbor/features/speed/speed_ui.dart';

/// 回归测试：BootGate 位于 Navigator 之上，首启选择框必须能借用 rootNavigatorKey 正常弹出。
/// 之前直接拿 BootGate 的 context 调 showDialog，会抛 "No Navigator" 并卡死在测速页。
void main() {
  testWidgets('rootNavigatorKey 上可以弹出节点选择框', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showNodePicker(
                  rootNavigatorKey.currentContext!,
                  ranked: const [
                    SpeedCandidate(ip: '20.200.245.245', monitors: ['中国香港'], compositeMs: 217, chinazMs: 713, ok: true, tlsOk: true),
                    SpeedCandidate(ip: '140.82.112.3', monitors: ['美国'], compositeMs: 356, ok: true, tlsOk: true),
                  ],
                  activeIp: null,
                  dismissible: false,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          theme: DocTheme.build(Brightness.light, const UiConfig()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('选择加速节点'), findsOneWidget);
    expect(find.text('综合延迟越低越好'), findsOneWidget);
    // 首行推荐 + 默认选中
    expect(find.text('推荐'), findsOneWidget);
    expect(find.textContaining('217ms'), findsOneWidget);
    expect(find.textContaining('站长工具 713ms'), findsOneWidget);
    expect(find.text('确认使用'), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
