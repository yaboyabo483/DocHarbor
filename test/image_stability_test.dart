import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/app/providers.dart';
import 'package:docharbor/app/theme.dart';
import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/core/io/media_cache.dart';
import 'package:docharbor/core/parse/html_inline.dart';
import 'package:docharbor/features/reader/markdown_view.dart';

class _FakeMediaCache extends MediaCache {
  _FakeMediaCache() : super(dio: Dio(), apiDio: Dio(), dir: Directory.systemTemp);

  int calls = 0;

  @override
  Future<Uint8List?> bytes(String url, {bool refresh = false}) async {
    calls++;
    return null;
  }
}

void main() {
  testWidgets('图片 Future 在父组件重建时不会重新请求/回到占位高度', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final cache = _FakeMediaCache();
    final rebuild = ValueNotifier<int>(0);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [mediaCacheProvider.overrideWithValue(cache)],
        child: MaterialApp(
          theme: DocTheme.build(Brightness.light, const UiConfig()),
          home: Scaffold(
            body: ValueListenableBuilder<int>(
              valueListenable: rebuild,
              builder: (context, value, _) => SingleChildScrollView(
                child: DocMarkdown(
                  markdown: '${htmlToMarkdown('图片：')}\n\n![封面](https://example.com/a.png)',
                  onTapLink: (text, href) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(cache.calls, 1);

    // 模拟速度/进度等通知导致的父级重建：Future 必须被缓存，不能重新进入加载态。
    rebuild.value++;
    await tester.pump();
    await tester.pumpAndSettle();
    expect(cache.calls, 1);
  });
}
