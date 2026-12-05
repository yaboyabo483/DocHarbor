import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/app_version.dart';
import 'package:docharbor/core/config/config_model.dart';
import 'package:docharbor/core/update/update_service.dart';

void main() {
  test('版本比较忽略 v 前缀和构建号', () {
    expect(AppVersion.compare('v1.0.9', '1.0.8'), greaterThan(0));
    expect(AppVersion.compare('1.0.9+10', '1.0.9'), 0);
    expect(AppVersion.compare('1.0.9', '1.1.0'), lessThan(0));
    expect(AppVersion.compare('v2.0', '1.9.9'), greaterThan(0));
  });

  test('常用仓库列表能往返 JSON', () {
    const cfg = RepoConfig(
      url: 'https://github.com/a/b',
      saved: ['https://github.com/a/b', 'https://github.com/c/d'],
    );
    final decoded = AppConfig.decode(
      const AppConfig(repo: cfg).toPrettyJson(),
    );
    expect(decoded.repo.saved, containsAll(['https://github.com/a/b', 'https://github.com/c/d']));
  });

  test('Release 解析与平台安装包选择', () {
    final release = AppRelease.fromJson({
      'tag_name': 'v9.9.9',
      'name': 'DocHarbor 9.9.9',
      'body': '更新内容',
      'html_url': 'https://github.com/yaboyabo483/DocHarbor/releases/tag/v9.9.9',
      'published_at': '2026-12-05T00:00:00Z',
      'assets': [
        {'name': 'doc.apk', 'browser_download_url': 'https://e/apk', 'size': 10},
        {'name': 'DocHarbor-windows-x64-portable.zip', 'browser_download_url': 'https://e/zip', 'size': 20},
      ],
    });
    expect(release.version, '9.9.9');
    expect(release.isNewer, isTrue);
    expect(release.platformAsset, isNotNull);
    expect(release.platformAsset!.url, startsWith('https://e/'));
    if (Platform.isAndroid) expect(release.platformAsset!.name, endsWith('.apk'));
    if (Platform.isWindows) expect(release.platformAsset!.name, endsWith('.zip'));
  });
}
