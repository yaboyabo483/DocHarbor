import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/boot/boot_gate.dart';
import 'providers.dart';
import 'router.dart';
import 'theme.dart';

/// 全应用唯一的根 Navigator key。
/// BootGate 位于 MaterialApp.builder 里（Navigator 之上），弹窗必须借这个 key 拿上下文。
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

class DocHarborApp extends ConsumerWidget {
  const DocHarborApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configStoreProvider).value;
    return MaterialApp.router(
      title: 'DocHarbor',
      debugShowCheckedModeBanner: false,
      theme: DocTheme.build(Brightness.light, config.ui),
      darkTheme: DocTheme.build(Brightness.dark, config.ui),
      themeMode: DocTheme.modeOf(config.ui),
      routerConfig: ref.watch(routerProvider),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => BootGate(child: child ?? const SizedBox.shrink()),
    );
  }
}
