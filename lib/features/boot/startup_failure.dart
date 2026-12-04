import 'package:flutter/material.dart';

/// 启动阶段任何异常都要落在这里。
///
/// release 构建里，`main()` 在 `runApp` 之前抛异常不会红屏、也不会弹窗，
/// 用户看到的就是纯黑——这条兜底路径就是为那种情况准备的。
class StartupFailureApp extends StatelessWidget {
  const StartupFailureApp({super.key, required this.error, this.logPath});

  final String error;
  final String? logPath;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF3B5BDB), useMaterial3: true),
      home: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.report_gmailerrorred_rounded, size: 28),
                    SizedBox(width: 10),
                    Text('启动失败', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('DocHarbor 没能在启动阶段完成初始化。下面是具体错误，复制它就能定位问题：'),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    error,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.5),
                  ),
                ),
                if (logPath != null) ...[
                  const SizedBox(height: 16),
                  Text('完整日志：$logPath', style: const TextStyle(fontSize: 12.5)),
                ],
                const SizedBox(height: 20),
                const Text(
                  '常见原因：存储目录不可写、数据库文件损坏、系统权限被拦截。\n'
                  '可以尝试清空应用数据后重开；仍然失败就把上面的错误发到 issue。',
                  style: TextStyle(fontSize: 12.5, height: 1.6),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
