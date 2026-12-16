import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/config/config_store.dart';
import 'package:docharbor/core/io/download_service.dart';
import 'package:docharbor/core/io/offline_archive.dart';
import 'package:docharbor/core/io/portable_paths.dart';
import 'package:docharbor/domain/models/repo_ref.dart';

void main() {
  test('整库离线：下载 zip 并解压后可按仓库路径读取正文和图片', () async {
    final temp = await Directory.systemTemp.createTemp('docharbor_archive_');
    addTearDown(() => temp.delete(recursive: true));

    final archive = Archive();
    final md = Uint8List.fromList(utf8.encode('# 首页\n\n正文'));
    final png = Uint8List.fromList(List<int>.generate(2048, (i) => i % 251));
    archive.addFile(ArchiveFile('repo-main/README.md', md.length, md));
    archive.addFile(ArchiveFile('repo-main/img/a.png', png.length, png));
    final zipped = ZipEncoder().encode(archive)!;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.headers.contentType = ContentType('application', 'zip');
      req.response.add(zipped);
      await req.response.close();
    });

    final paths = await AppPaths.init(portable: false, overrideRoot: temp.path);
    final configFile = File('${temp.path}/config.json');
    await configFile.writeAsString(jsonEncode({
      'browse': {'downloadDir': '${temp.path}/out'},
    }));
    final store = await ConfigStore.open(configFile);
    addTearDown(store.dispose);

    final download = DownloadService(
      plain: Dio(),
      api: Dio(),
      config: store,
      paths: paths,
    );
    final offline = OfflineArchive(paths: paths, download: download);

    final result = await offline.ensure(
      repo: const RepoRef(owner: 'o', repo: 'r'),
      repoId: 'o/r',
      ref: 'main',
      archiveUrlOverride: 'http://127.0.0.1:${server.port}/repo-main.zip',
      apiUrlOverride: '',
    );

    expect(result.files, 2);
    expect(result.cached, isFalse);
    expect(await offline.fileFor('o/r', 'main', 'README.md')!.readAsString(), contains('# 首页'));
    expect((await offline.fileFor('o/r', 'main', 'img/a.png')!.readAsBytes()).length, 2048);
    expect(offline.hasArchive('o/r', 'main'), isTrue);
  });
}
