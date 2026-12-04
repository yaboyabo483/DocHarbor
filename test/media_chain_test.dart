import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/io/media_cache.dart';
import 'package:docharbor/core/net/dio_factory.dart';
import 'package:docharbor/core/net/ip_override_adapter.dart';
import 'package:docharbor/core/net/ip_table.dart';
import 'package:docharbor/core/net/urls.dart';
import 'package:docharbor/domain/models/repo_ref.dart';

List<MediaFallback> _fallbacks() => const [
      MediaFallback(label: 'jsDelivr', build: Urls.jsDelivrFromRaw),
      MediaFallback(label: 'API raw', build: Urls.apiRawFromRaw, needsAuth: true),
    ];

void main() {
  group('取图链路', () {
    test('raw 地址能推出 jsDelivr 与 API raw', () {
      const raw = 'https://raw.githubusercontent.com/acme/handbook/main/a/b.png';
      expect(Urls.jsDelivrFromRaw(raw), 'https://cdn.jsdelivr.net/gh/acme/handbook@main/a/b.png');
      expect(
        Urls.apiRawFromRaw(raw),
        'https://api.github.com/repos/acme/handbook/contents/a/b.png?ref=main',
      );
    });

    test('中文路径原样保留，ref 做 query 编码', () {
      final raw = Urls.raw(const RepoRef(owner: 'o', repo: 'r'), 'main', '图片/甲.jpeg');
      expect(raw, contains('%E5%9B%BE%E7%89%87'));
      final api = Urls.apiRawFromRaw(raw);
      expect(api, contains('contents/%E5%9B%BE%E7%89%87/%E7%94%B2.jpeg'));
      expect(api, contains('ref=main'));
    });

    test('非 raw 地址推不出备用链路', () {
      expect(Urls.jsDelivrFromRaw('https://example.com/x.png'), isEmpty);
      expect(Urls.apiRawFromRaw('https://example.com/x.png'), isEmpty);
    });

    test('候选顺序：raw → jsDelivr → API raw', () {
      final tmp = Directory.systemTemp.createTempSync('docharbor_media_test');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final adapter = IpOverrideAdapter(table: () => IpTable.empty);
      final media = MediaCache(
        dio: NetFactory.plain(adapter: adapter),
        apiDio: NetFactory.github(adapter: adapter),
        dir: tmp,
      )..fallbacks = _fallbacks();

      const raw = 'https://raw.githubusercontent.com/o/r/main/x.png';
      expect(media.candidateUrls(raw), [
        raw,
        'https://cdn.jsdelivr.net/gh/o/r@main/x.png',
        'https://api.github.com/repos/o/r/contents/x.png?ref=main',
      ]);
    });
  });

  test('真实网络：仓库里的图片能取到字节', () async {
    final tmp = Directory.systemTemp.createTempSync('docharbor_media_net');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final adapter = IpOverrideAdapter(table: () => IpTable.empty, connectTimeout: const Duration(seconds: 10));
    final media = MediaCache(
      dio: NetFactory.plain(adapter: adapter),
      apiDio: NetFactory.github(adapter: adapter),
      dir: tmp,
    )..fallbacks = _fallbacks();

    final url = Urls.raw(
      const RepoRef(owner: 'github', repo: 'explore'),
      'main',
      'topics/flutter/flutter.png',
    );

    final Uint8List? bytes = await media.bytes(url).timeout(
      const Duration(seconds: 60),
      onTimeout: () => null,
    );

    if (bytes == null) {
      markTestSkipped('当前网络三条链路都不通，跳过（不影响逻辑正确性）');
      return;
    }
    expect(bytes.length, greaterThan(1024), reason: '拿到的应该是真实 JPEG 而不是错误页');
    // 磁盘应落一份缓存，二次调用不再走网络
    final again = await media.bytes(url);
    expect(again?.length, bytes.length);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('raw 域判死后，仅靠备用链路也能取到图', () async {
    final tmp = Directory.systemTemp.createTempSync('docharbor_media_fb');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final adapter = IpOverrideAdapter(table: () => IpTable.empty, connectTimeout: const Duration(seconds: 10));
    final media = MediaCache(
      dio: NetFactory.plain(adapter: adapter),
      apiDio: NetFactory.github(adapter: adapter),
      dir: tmp,
    )..fallbacks = _fallbacks();

    media.debugMarkRawDown();
    final url = Urls.raw(
      const RepoRef(owner: 'github', repo: 'explore'),
      'main',
      'topics/flutter/flutter.png',
    );
    expect(media.candidateUrls(url).first, isNot(url), reason: 'raw 已被摘掉');

    final bytes = await media.bytes(url).timeout(const Duration(seconds: 60), onTimeout: () => null);
    if (bytes == null) {
      markTestSkipped('CDN 与 API 都不可用，跳过');
      return;
    }
    expect(bytes.length, greaterThan(1024));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
