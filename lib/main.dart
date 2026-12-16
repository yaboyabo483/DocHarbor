import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider_android/path_provider_android.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/boot/connectivity.dart';import 'core/boot/orchestrator.dart';
import 'core/boot/prefetch_queue.dart';
import 'core/config/config_model.dart';
import 'core/config/config_store.dart';
import 'core/io/logging.dart';
import 'core/io/download_service.dart';
import 'core/io/media_cache.dart';
import 'core/io/offline_archive.dart';
import 'core/io/portable_paths.dart';
import 'core/net/dio_factory.dart';
import 'core/net/urls.dart';
import 'core/net/github/contents_api.dart';
import 'core/net/github/html_scrape.dart';
import 'core/net/github/raw_source.dart';
import 'core/net/github/repo_api.dart';
import 'core/net/github/trees_api.dart';
import 'core/net/ip_override_adapter.dart';
import 'core/net/ip_table.dart';
import 'core/source/chain.dart';
import 'core/speed/service.dart';
import 'core/store/db.dart';
import 'core/store/index_store.dart';
import 'core/store/speed_store.dart';
import 'core/update/update_service.dart';
import 'domain/models/repo_ref.dart';
import 'features/boot/startup_failure.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await _boot();
  } catch (e, st) {
    // release 下 main() 在 runApp 之前抛异常只会得到一块黑屏，必须兜成可读的错误页
    String? logPath;
    try {
      logPath = AppPaths.I.logFile.path;
    } catch (_) {
      logPath = null;
    }
    try {
      Log.e('main', '启动失败', e, st);
    } catch (_) {
      // 日志都写不了就只靠屏幕上的文字
    }
    runApp(StartupFailureApp(error: '$e', logPath: logPath));
  }
}

Future<void> _boot() async {
  // Dart 插件注册表在某些构建/加载路径下不会被引擎调用（实测 Android release 有此情况），
  // 表现就是 path_provider 抛 MissingPluginException、启动即黑屏。这里补一次显式注册。
  if (Platform.isAndroid) {
    try {
      PathProviderAndroid.registerWith();
    } catch (e) {
      Log.w('main', 'path_provider 显式注册失败：$e');
    }
  }

  final paths = await AppPaths.init();
  Log.attachFile(paths.logFile);

  // 任何 UI 构建异常都写进日志，否则"设置打不开"这类问题在 Windows 上只能靠猜
  FlutterError.onError = (details) {
    Log.e('flutter', details.exceptionAsString(), details.exception, details.stack);
    if (kDebugMode) FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Log.e('isolate', '$error', error, stack);
    return true;
  };

  Log.i('main', '数据目录 ${paths.displayRoot}（便携=${paths.portable}）');

  final configStore = await ConfigStore.open(paths.configFile);

  var store = Store.disabled();
  try {
    // 打开数据库是唯一"可能既不成功也不失败"的环节（native 库加载异常时能卡住），
    // 给它一个硬超时：宁可没有缓存，也不能让用户对着黑屏。
    store = Store(await AppDb.open(paths.dbFile).timeout(const Duration(seconds: 8)));
  } catch (e, st) {
    Log.e('main', '数据库不可用，进入无缓存模式', e, st);
  }

  final adapter = IpOverrideAdapter(table: () => IpTable.empty);
  final githubDio = NetFactory.github(
    adapter: adapter,
    token: () => configStore.value.repo.token,
  );
  final plainDio = NetFactory.plain(adapter: adapter);
  final probeDio = NetFactory.plain(baseUrl: 'https://mping.chinaz.com');

  final speed = SpeedService(
    store: SpeedStore(store),
    adapter: adapter,
    probeDio: probeDio,
    config: () => configStore.value,
  );
  // 不在首帧前等节点体检：老节点+弱网时这一步能堵 4~8 秒，表现就是纯黑屏
  unawaited(speed.restore());

  final chain = SourceChain(
    repo: _repoOf(configStore.value),
    trees: TreesApi(githubDio),
    contents: ContentsApi(githubDio),
    html: HtmlScrapeApi(plainDio),
    repoApi: RepoApi(githubDio),
    raw: RawSource(plain: plainDio, api: githubDio),
    config: configStore.value,
    store: store,
    indexStore: IndexStore(store),
  );

  final connectivity = ConnectivityWatcher(
    probe: () async {
      // 绝不能拿 API 当连通性探针：未登录只有 60 次/小时，
      // 一个 30s 轮询就能把额度吃光（真实踩过的坑）。改用静态资源。
      try {
        final resp = await plainDio.get<dynamic>(
          'https://github.com/robots.txt',
          options: Options(
            method: 'GET',
            receiveTimeout: const Duration(seconds: 5),
            sendTimeout: const Duration(seconds: 5),
            extra: const {'no_retry': true},
            validateStatus: (code) => code != null && code < 500,
          ),
        );
        if (resp.statusCode != null && resp.statusCode! < 500) return true;
      } catch (_) {
        // 落到系统网络状态兜底
      }
      try {
        final results = await Connectivity().checkConnectivity();
        return !results.every((r) => r == ConnectivityResult.none);
      } catch (_) {
        return false;
      }
    },
  );
  // 不能在 runApp 之前 await：一次坏节点的探测会把冷启动拖到 20s 以上
  unawaited(connectivity.start());

  final media = MediaCache(dio: plainDio, apiDio: githubDio, dir: paths.attachmentsDir);
  // 取图链路：raw → jsDelivr（CDN，不占配额）→ API raw（带 token，必通）
  media.fallbacks = const [
    MediaFallback(label: 'jsDelivr', build: Urls.jsDelivrFromRaw),
    MediaFallback(label: 'API raw', build: Urls.apiRawFromRaw, needsAuth: true),
  ];
  final prefetch = PrefetchQueue(
    max: configStore.value.prefetch.queueMax,
    concurrency: configStore.value.prefetch.wifiConcurrency,
  );

  final download = DownloadService(
    plain: plainDio,
    api: githubDio,
    config: configStore,
    paths: paths,
  );

  final update = UpdateService(dio: githubDio, store: store);
  final archive = OfflineArchive(paths: paths, download: download);

  final controller = RepoController(
    configStore: configStore,
    store: store,
    chain: chain,
    speed: speed,
    connectivity: connectivity,
    prefetch: prefetch,
    media: media,
    paths: paths,
    archive: archive,
  );

  connectivity.onChanged.listen((online) {
    controller.setOffline(!online);
    if (online && !controller.localMode && controller.hasTree) {
      Log.i('net', '网络恢复');
    }
  });

  final services = AppServices(
    paths: paths,
    config: configStore,
    store: store,
    adapter: adapter,
    githubDio: githubDio,
    plainDio: plainDio,
    probeDio: probeDio,
    speed: speed,
    chain: chain,
    media: media,
    download: download,
    archive: archive,
    prefetch: prefetch,
    connectivity: connectivity,
    controller: controller,
    update: update,
  );

  runApp(
    ProviderScope(
      overrides: [servicesProvider.overrideWithValue(services)],
      child: const DocHarborApp(),
    ),
  );
}

RepoRef _repoOf(AppConfig cfg) => RepoRef.tryParse(cfg.repo.url) ?? RepoRef.none;
