import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/boot/connectivity.dart';
import '../core/boot/orchestrator.dart';
import '../core/boot/prefetch_queue.dart';
import '../core/config/config_store.dart';
import '../core/io/download_service.dart';
import '../core/io/media_cache.dart';
import '../core/io/offline_archive.dart';
import '../core/io/portable_paths.dart';
import '../core/net/ip_override_adapter.dart';
import '../core/source/chain.dart';
import '../core/speed/service.dart';
import '../core/store/db.dart';
import '../core/update/update_service.dart';

/// 全部长生命周期对象在 main() 里构造一次，避免 Provider 层层依赖与重建。
class AppServices {
  const AppServices({
    required this.paths,
    required this.config,
    required this.store,
    required this.adapter,
    required this.githubDio,
    required this.plainDio,
    required this.probeDio,
    required this.speed,
    required this.chain,
    required this.media,
    required this.download,
    required this.archive,
    required this.prefetch,
    required this.connectivity,
    required this.controller,
    required this.update,
  });

  final AppPaths paths;
  final ConfigStore config;
  final Store store;
  final IpOverrideAdapter adapter;
  final Dio githubDio;
  final Dio plainDio;
  final Dio probeDio;
  final SpeedService speed;
  final SourceChain chain;
  final MediaCache media;
  final DownloadService download;
  final OfflineArchive archive;
  final PrefetchQueue prefetch;
  final ConnectivityWatcher connectivity;
  final RepoController controller;
  final UpdateService update;
}

final servicesProvider = Provider<AppServices>(
  (ref) => throw UnimplementedError('AppServices 必须由 main() 注入'),
);

final controllerProvider = ChangeNotifierProvider<RepoController>(
  (ref) => ref.watch(servicesProvider).controller,
);

final configStoreProvider = ChangeNotifierProvider<ConfigStore>(
  (ref) => ref.watch(servicesProvider).config,
);

final speedProvider = ChangeNotifierProvider<SpeedService>(
  (ref) => ref.watch(servicesProvider).speed,
);

final connectivityProvider = Provider<ConnectivityWatcher>(
  (ref) => ref.watch(servicesProvider).connectivity,
);

final mediaCacheProvider = Provider<MediaCache>(
  (ref) => ref.watch(servicesProvider).media,
);

final downloadProvider = Provider<DownloadService>(
  (ref) => ref.watch(servicesProvider).download,
);

final updateServiceProvider = Provider<UpdateService>(
  (ref) => ref.watch(servicesProvider).update,
);
