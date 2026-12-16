import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/shell/shell_page.dart';
import 'app.dart';

/// 阅读页是主舞台；其余页面用 query 参数区分，保持 URL 可回退。
final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    // 调试/验收用：--dart-define=START_ROUTE=/settings 可直接进某个页面
    initialLocation: const String.fromEnvironment('START_ROUTE', defaultValue: '/'),
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const ShellPage(initialTab: 0),
      ),
      GoRoute(
        path: '/doc',
        builder: (context, state) => ShellPage(
          initialTab: 0,
          docId: state.uri.queryParameters['id'],
          anchor: state.uri.queryParameters['a'],
          searchText: state.uri.queryParameters['q'],
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => const ShellPage(initialTab: 2),
      ),
      GoRoute(
        path: '/snapshots',
        builder: (context, state) => const ShellPage(initialTab: 3),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const ShellPage(initialTab: 4),
      ),
    ],
    errorBuilder: (context, state) => Material(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.explore_off_rounded, size: 48),
            const SizedBox(height: 12),
            Text('页面不存在：${state.uri}'),
            TextButton(onPressed: () => context.go('/'), child: const Text('回到首页')),
          ],
        ),
      ),
    ),
  );
});
