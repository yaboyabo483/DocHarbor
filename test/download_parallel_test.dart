import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/config/config_store.dart';
import 'package:docharbor/core/io/download_service.dart';
import 'package:docharbor/core/io/portable_paths.dart';
import 'package:docharbor/domain/models/repo_ref.dart';
import 'package:docharbor/domain/models/tree_snapshot.dart';

class _FixedAdapter implements HttpClientAdapter {
  _FixedAdapter(this.bytes);

  final List<int> bytes;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
        Headers.contentTypeHeader: ['application/octet-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('小文件下载：不足 1KB 的正文也应保存成功', () async {
    final temp = await Directory.systemTemp.createTemp('docharbor_small_');
    addTearDown(() => temp.delete(recursive: true));

    final bytes = Uint8List.fromList(utf8.encode('净口神咒：丹朱口神，吐秽除氛。'));
    expect(bytes.length, lessThan(1024));

    final paths = await AppPaths.init(portable: false, overrideRoot: temp.path);
    final configFile = File('${temp.path}/config.json');
    await configFile.writeAsString(jsonEncode({
      'browse': {'downloadDir': '${temp.path}/out'},
    }));
    final store = await ConfigStore.open(configFile);
    addTearDown(store.dispose);

    final service = DownloadService(
      plain: Dio()..httpClientAdapter = _FixedAdapter(bytes),
      api: Dio()..httpClientAdapter = _FixedAdapter(bytes),
      config: store,
      paths: paths,
    );

    final saved = await service.download(
      repo: const RepoRef(owner: 'o', repo: 'r'),
      ref: 'main',
      entry: TreeEntry(path: '口诀.md', sha: 'x', size: bytes.length),
    );

    final got = await File(saved).readAsBytes();
    expect(got, bytes);
  });

  test('大文件分片下载：Range 服务器上能并行拉取并合并出完整文件', () async {
    final temp = await Directory.systemTemp.createTemp('docharbor_dl_');
    addTearDown(() => temp.delete(recursive: true));

    const total = 9 * 1024 * 1024 + 123;
    final data = Uint8List(total);
    for (var i = 0; i < total; i++) {
      data[i] = i % 251;
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((req) async {
      requests++;
      final range = req.headers.value('range');
      final res = req.response;
      if (range != null) {
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
        final start = int.parse(m!.group(1)!);
        final end = int.parse(m.group(2)!);
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
        res.add(data.sublist(start, end + 1));
      } else {
        res.add(data);
      }
      await res.close();
    });

    final paths = await AppPaths.init(portable: false, overrideRoot: temp.path);
    final configFile = File('${temp.path}/config.json');
    await configFile.writeAsString(jsonEncode({
      'browse': {'downloadDir': '${temp.path}/out'},
    }));
    final store = await ConfigStore.open(configFile);
    addTearDown(store.dispose);

    final service = DownloadService(
      plain: Dio(),
      api: Dio(),
      config: store,
      paths: paths,
    );

    final saved = await service.downloadFromUrl(
      url: 'http://127.0.0.1:${server.port}/big.bin',
      fileName: 'big.bin',
      expectedBytes: total,
      onProgress: (_, __) {},
    );

    final file = File(saved);
    expect(await file.length(), total);
    final got = await file.readAsBytes();
    expect(got.length, total);
    expect(got[0], 0);
    expect(got[total - 1], (total - 1) % 251);
    expect(requests, greaterThan(1), reason: '应触发分片并发请求');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
