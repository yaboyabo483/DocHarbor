import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/nav_graph.dart';
import '../../domain/models/outline.dart';
import '../../domain/models/quality.dart';
import '../../domain/models/repo_ref.dart';
import '../../domain/models/snapshot_scope.dart';
import '../../domain/models/tree_snapshot.dart';
import '../config/config_model.dart';
import '../config/config_store.dart';
import '../io/library_export.dart';
import '../io/logging.dart';
import '../io/media_cache.dart';
import '../io/offline_archive.dart';
import '../io/portable_paths.dart';
import '../net/urls.dart';
import '../parse/doc_discovery.dart';
import '../parse/file_kind.dart';
import '../parse/lazy_blocks.dart';
import '../parse/link_scan.dart';
import '../parse/nav_build.dart';
import '../parse/quality.dart';
import '../parse/tree_index.dart';
import '../source/chain.dart';
import '../speed/service.dart';
import '../store/db.dart';
import '../store/doc_store.dart';
import '../store/index_store.dart';
import '../store/library_store.dart';
import '../store/speed_store.dart';
import '../store/sync_store.dart';
import '../sync/engine.dart';
import 'connectivity.dart';
import 'prefetch_queue.dart';
import 'state.dart';

class SnapshotEstimate {
  const SnapshotEstimate({required this.docs, required this.images, required this.bytes});

  final int docs;
  final int images;
  final int bytes;

  String get humanBytes {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

/// 双模式启动编排 + 阅读状态 + 预取 + 同步触发，全部集中在这一个控制器里。
/// UI 只读字段、调方法，不再各自拼启动时序。
class RepoController extends ChangeNotifier {
  RepoController({
    required this.configStore,
    required this.store,
    required this.chain,
    required this.speed,
    required this.connectivity,
    required this.prefetch,
    required this.media,
    required this.paths,
    required this.archive,
  })  : indexStore = IndexStore(store),
        docStore = DocStore(store),
        syncStore = SyncStore(store),
        speedStore = SpeedStore(store),
        libraryStore = LibraryStore(store) {
    configStore.addListener(_onConfigChanged);
  }

  void _onConfigChanged() {
    chain.config = config;
    media.persistToDisk = config.snapshot.auto;
  }

  final ConfigStore configStore;
  final Store store;
  final SourceChain chain;
  final SpeedService speed;
  final ConnectivityWatcher connectivity;
  final PrefetchQueue prefetch;
  final MediaCache media;
  final AppPaths paths;
  final OfflineArchive archive;

  final IndexStore indexStore;
  final DocStore docStore;
  final SyncStore syncStore;
  final SpeedStore speedStore;
  final LibraryStore libraryStore;

  /// 用户手动切到离线；和网络状态共同决定 offline。
  bool manualOffline = false;

  /// 本机已缓存的资料库清单（设置页展示/切换用）。
  List<LibraryInfo> libraryList = const [];
  String _autoSnapFor = '';

  AppConfig get config => configStore.value;

  // ---- 状态 ----
  BootPhase phase = BootPhase.idle;
  String? fatalError;
  String sourceLabel = '—';
  String? warning;
  bool localMode = false;
  bool offline = false;
  bool syncing = false;
  SyncProgress? syncProgress;
  bool speedNudged = false;

  RepoRef repoRef = RepoRef.none;
  String repoId = '';
  String ref = '';

  TreeSnapshot? treeSnapshot;
  TreeIndex? treeIndex;
  Map<String, DocNode> docs = {};
  RepoTree repoTree = RepoTree.empty;
  NavGraph nav = NavGraph.empty;
  Set<String> orphanGroups = {};

  String? currentDocId;
  String? currentFolderPath;
  TreeEntry? currentFile;
  FileKind currentFileKind = FileKind.binary;
  String? fileText;
  Uint8List? fileBytes;
  List<MdBlock> fileBlocks = const [];
  bool loadingFile = false;
  String? fileError;
  String? currentMarkdown;
  String? currentSource;
  bool loadingDoc = false;
  bool docFromCache = false;
  List<MdBlock> blocks = const [];
  List<OutlineItem> outline = const [];
  Quality quality = Quality.ok;
  String? pendingAnchor;
  String? pendingSearchText;
  int searchJumpSerial = 0;
  double readProgress = 0;
  int cachedDocCount = 0;

  int networkTreeMs = 0;
  int firstPaintMs = 0;

  bool _booting = false;
  Future<void>? _bootInFlight;
  final Stopwatch _sinceLaunch = Stopwatch();

  String get repoName => repoRef.repo;
  String get displaySource => offline ? '离线缓存' : sourceLabel;
  DocNode? get currentDoc => currentDocId == null ? null : docs[currentDocId!];
  bool get hasTree => treeSnapshot != null && (docs.isNotEmpty || (treeIndex?.blobCount ?? 0) > 0);
  bool get lenient => config.browse.lenient;
  int get docCount => docs.length;
  int get fileCount => treeIndex?.blobCount ?? 0;

  bool isCurrentDoc(String id) => currentDocId == id && currentFile == null;
  bool isCurrentFolder(String path) => currentFolderPath == path && currentDocId == null && currentFile == null;
  bool isCurrentFile(String path) => currentFile?.path == path;

  TreeEntry? entryAt(String path) => treeIndex?.blob(path);

  List<TreeEntry> folderFiles(String dir) {
    final index = treeIndex;
    if (index == null) return const [];
    final out = index.blobsIn(dir).map(index.blob).whereType<TreeEntry>().toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  List<String> folderDirs(String dir) => treeIndex?.childDirs(dir) ?? const [];

  /// 一键下载用：目录下所有文件（含子目录）。
  List<TreeEntry> folderFilesRecursive(String dir) {
    final index = treeIndex;
    if (index == null) return const [];
    final prefix = dir.isEmpty ? '' : '$dir/';
    final out = index.byPath.values
        .where((e) => dir.isEmpty ? true : e.path.startsWith(prefix))
        .toList()
      ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    return out;
  }

  String folderTitle(String path) {
    if (path.isEmpty) return '资料库';
    final i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  // ---- 启动 ----
  /// 启动入口：并发调用共享同一个 Future。
  ///
  /// 首启欢迎页要 await「目录加载完成」，而保存仓库、设置页、网络恢复都可能同时触发
  /// boot；旧实现靠 `_booting` 直接 return，等待方会误以为已经加载完，于是欢迎页提前
  /// 收场、测速被跳过——这正是首启直接掉进首页的根因之一。
  Future<void> boot() {
    final running = _bootInFlight;
    if (running != null) return running;
    late final Future<void> tracked;
    tracked = _bootOnce().whenComplete(() {
      if (identical(_bootInFlight, tracked)) _bootInFlight = null;
    });
    _bootInFlight = tracked;
    return tracked;
  }

  Future<void> _bootOnce() async {
    if (_booting) return;
    _booting = true;
    chain.config = config;
    media.persistToDisk = config.snapshot.auto;
    _sinceLaunch.start();
    ref = config.repo.branch.trim();
    final parsed = RepoRef.tryParse(config.repo.url);
    repoRef = parsed ?? RepoRef.none;
    repoId = repoRef.isConfigured ? repoRef.fullName : '';

    // 没有仓库就停在欢迎页，绝不带着空目标去发请求
    if (!repoRef.isConfigured) {
      phase = BootPhase.idle;
      warning = '尚未选择资料库';
      _booting = false;
      notifyListeners();
      return;
    }
    chain.useRepo(repoRef);

    phase = BootPhase.cacheSkeleton;
    offline = connectivity.offline || manualOffline;
    notifyListeners();

    try {
      final cached = await indexStore.loadTree(repoId, ref: ref.isEmpty ? null : ref);
      if (cached != null) {
        await _applyTree(cached, fromCache: true);
        firstPaintMs = _sinceLaunch.elapsedMilliseconds;
        Log.i('boot', '首屏骨架就绪 ${firstPaintMs}ms（缓存 ${cached.entries.length} 条）');
        if (config.launch.mode == LaunchMode.local) {
          localMode = true;
          sourceLabel = '本地库';
          await _openFirstDoc(preferNetwork: false);
          phase = BootPhase.ready;
          notifyListeners();
          unawaited(_maybeAutoSync());
          unawaited(refreshLibraries());
          _autoSnapshotAfterBoot();
          _booting = false;
          return;
        }
        phase = BootPhase.networkLoading;
        notifyListeners();
      } else {
        warning = '尚未保存本地副本';
      }

      final loaded = await _fetchTree(forceNetwork: false);
      if (!loaded && cached == null) {
        phase = BootPhase.failed;
        fatalError = '无法获取仓库内容，请检查网络或更换仓库地址';
        notifyListeners();
        _booting = false;
        return;
      }
      await _openFirstDoc(preferNetwork: true);
      phase = connectivity.online ? BootPhase.ready : BootPhase.degraded;
      unawaited(refreshLibraries());
      _autoSnapshotAfterBoot();
    } catch (e, st) {
      Log.e('boot', '启动失败', e, st);
      fatalError = '$e';
      phase = hasTree ? BootPhase.degraded : BootPhase.failed;
    } finally {      _booting = false;
      notifyListeners();
    }
  }

  Future<bool> _fetchTree({required bool forceNetwork}) async {
    if (offline && !forceNetwork) {
      sourceLabel = '离线缓存';
      return hasTree;
    }
    final sw = Stopwatch()..start();
    try {
      final result = await chain.loadTree(
        repoId: repoId,
        branch: ref.isEmpty ? null : ref,
        forceNetwork: forceNetwork,
      );
      networkTreeMs = sw.elapsedMilliseconds;
      sourceLabel = result.label;
      warning = result.warning ?? warning;
      ref = result.snapshot.ref;
      if (result.repo.fullName != repoRef.fullName) {
        // fork 接管后，后续正文/附件都要跟着换仓库
        repoRef = result.repo;
      }
      await indexStore.saveTree(repoId, result.snapshot);
      await indexStore.upsertRepo(
        id: repoId,
        owner: repoRef.owner,
        name: repoRef.repo,
        url: repoRef.htmlUrl,
        ref: ref,
        treeSha: result.snapshot.treeSha,
        sourceLabel: sourceLabel,
      );
      await _applyTree(result.snapshot, fromCache: false);
      notifyListeners();
      return true;
    } catch (e) {
      final msg = '$e';
      Log.w('boot', '拉树失败：$msg');
      // 限流是"能联网但没额度"，必须让用户看见并知道去填 Token
      if (msg.contains('限流') || msg.contains('403')) warning = msg;
      sourceLabel = hasTree ? '本地缓存' : sourceLabel;
      if (!hasTree) fatalError ??= msg;
      return false;
    }
  }

  Future<void> _applyTree(TreeSnapshot snapshot, {required bool fromCache}) async {
    final previousIds = docs.keys.toSet();
    treeSnapshot = snapshot;
    treeIndex = TreeIndex(snapshot.entries);
    final discovery = discoverDocs(treeIndex!);
    docs = discovery.docs;
    orphanGroups = discovery.orphanGroups;
    repoTree = _buildRepoTree();
    ref = snapshot.ref;

    if (currentFolderPath != null &&
        currentFolderPath!.isNotEmpty &&
        !(treeIndex?.hasDir(currentFolderPath!) ?? false)) {
      currentFolderPath = null;
    }
    if (currentFile != null && !(treeIndex?.hasBlob(currentFile!.path) ?? false)) {
      currentFile = null;
      fileText = null;
      fileBytes = null;
      fileBlocks = const [];
      fileError = null;
    }

    await indexStore.saveIndex(
      repoId: repoId,
      nodes: docs,
      edges: const [],
      attachments: discovery.attachments,
    );

    await _loadCachedBodies();
    _rebuildGraph();

    final added = docs.keys.where((id) => !previousIds.contains(id)).length;
    final removed = previousIds.where((id) => !docs.containsKey(id)).length;
    Log.i('boot', '树就绪：${docs.length} 篇（新增 $added / 移除 $removed，源 $sourceLabel）');
    if (currentDocId != null && !docs.containsKey(currentDocId)) {
      currentDocId = null;
      currentMarkdown = null;
      blocks = const [];
    }
    notifyListeners();
  }

  RepoTree _buildRepoTree() => buildRepoTree(docs, index: treeIndex, showFiles: config.browse.lenient);

  /// 设置里切换严格/宽容模式后，只重建目录树，不重新拉网络。
  void rebuildTreeForMode() {
    repoTree = _buildRepoTree();
    notifyListeners();
  }

  /// 已缓存正文全部扫一遍构图：这正是"导航图随使用越来越完整"的机制。
  Future<void> _loadCachedBodies() async {
    final bodies = await docStore.allBodies(repoId);
    cachedDocCount = bodies.length;
    if (bodies.isEmpty) return;

    final registry = LinkResolver(owner: repoRef.owner, repo: repoRef.repo, index: treeIndex!, pathToDocId: _pathToDocId());
    final edges = <DocEdge>[];
    for (final entry in bodies.entries) {
      final node = docs[entry.key];
      if (node == null) continue;
      for (final link in LinkScanner.scan(entry.value)) {
        if (link.isImage) continue;
        final resolved = registry.resolve(node.path, link.href, fromDocId: node.id);
        if (resolved.kind == EdgeKind.external) continue;
        edges.add(
          DocEdge(
            from: node.id,
            to: resolved.docId ?? resolved.path ?? resolved.raw,
            text: link.text,
            kind: resolved.kind,
            anchor: resolved.anchor,
            raw: link.href,
          ),
        );
      }
    }
    nav = buildNavGraph(nodes: docs, edges: edges);
  }

  void _rebuildGraph() {
    nav = buildNavGraph(nodes: docs, edges: const []);
  }

  Map<String, String> _pathToDocId() => {for (final n in docs.values) n.path: n.id};

  /// UI 层解析链接/图片只用这一个入口，规则与构图时完全一致。
  LinkResolver? get resolver {
    final index = treeIndex;
    if (index == null) return null;
    return LinkResolver(
      owner: repoRef.owner,
      repo: repoRef.repo,
      index: index,
      pathToDocId: _pathToDocId(),
    );
  }

  /// 相对图片 → raw 绝对 URL（供渲染前改写 markdown）。
  String? imageUrlForPath(String path) {
    final local = archive.fileFor(repoId, ref, path);
    if (local != null) return Uri.file(local.path).toString();
    return Urls.raw(repoRef, ref, path);
  }

  String? imageUrl(String href) {
    final r = resolver;
    final id = currentDocId;
    if (r == null || id == null) return null;
    final node = docs[id];
    if (node == null) return null;
    final resolved = r.resolve(node.path, href, fromDocId: id);
    final path = resolved.path;
    if (path == null) return null;
    return imageUrlForPath(path);
  }

  /// 非 README 的 markdown 文件里也有相对图片，从它自己的路径解析。
  String? imageUrlFrom(String fromPath, String href) {
    final r = resolver;
    if (r == null) return null;
    final resolved = r.resolve(fromPath, href);
    final path = resolved.path;
    if (path == null) return null;
    return imageUrlForPath(path);
  }

  /// 文件视图里的内部链接：文档 / 目录 / 另一个文件都能继续点。
  Future<void> openLinkFromFile(TreeEntry file, String href) async {
    final r = resolver;
    if (r == null) return;
    final resolved = r.resolve(file.path, href);
    final path = resolved.path;
    if (resolved.isFolder && path != null) {
      openFolder(path);
      return;
    }
    final docId = resolved.docId;
    if (docId != null && docs.containsKey(docId)) {
      await openDoc(docId, anchor: resolved.anchor);
      return;
    }
    if (path != null) {
      final entry = entryAt(path);
      if (entry != null) await openFile(entry);
    }
  }

  /// 点链接：文档走内部路由，目录显示文件列表，附件交给文件视图。
  ({String kind, String? docId, String? anchor, String? attachment, String? folder, String? raw})?
      resolveForUi(String href) {
    final r = resolver;
    final id = currentDocId;
    if (r == null || id == null) return null;
    final node = docs[id];
    if (node == null) return null;
    final resolved = r.resolve(node.path, href, fromDocId: id);
    return (
      kind: resolved.kind.name,
      docId: resolved.docId,
      anchor: resolved.anchor,
      attachment: resolved.isAttachment ? resolved.path : null,
      folder: resolved.isFolder ? resolved.path : null,
      raw: href,
    );
  }

  Future<void> _openFirstDoc({required bool preferNetwork}) async {
    // 有"最近阅读"就续读那篇，否则回到首页/第一篇
    String? target;
    try {
      for (final id in await docStore.recentDocs(repoId, limit: 3)) {
        if (docs.containsKey(id)) {
          target = id;
          break;
        }
      }
    } catch (_) {}
    target ??= docs.containsKey('')
        ? ''
        : (nav.dfsOrder.isNotEmpty ? nav.dfsOrder.first : (docs.isEmpty ? null : docs.keys.first));
    if (target != null) {
      await openDoc(target, preferNetwork: preferNetwork);
    } else if (docs.isEmpty) {
      // 纯文件仓库：没有 README 也能进目录看文件
      openFolder('');
    }
  }

  // ---- 目录 / 文件浏览 ----

  void openFolder(String path) {
    currentFolderPath = path;
    currentDocId = null;
    pendingSearchText = null;
    currentMarkdown = null;
    blocks = const [];
    outline = const [];
    currentFile = null;
    fileText = null;
    fileBytes = null;
    fileBlocks = const [];
    fileError = null;
    loadingFile = false;
    loadingDoc = false;
    notifyListeners();
  }

  Future<void> openFile(TreeEntry entry) async {
    final kind = FileKinds.of(entry.path, size: entry.size);
    currentFile = entry;
    currentFileKind = kind;
    currentFolderPath = null;
    currentDocId = null;
    pendingSearchText = null;
    currentMarkdown = null;
    blocks = const [];
    outline = const [];
    fileText = null;
    fileBytes = null;
    fileBlocks = const [];
    fileError = null;
    loadingFile = true;
    notifyListeners();

    if (kind == FileKind.binary) {
      loadingFile = false;
      notifyListeners();
      return;
    }

    try {
      final local = archive.fileFor(repoId, ref, entry.path);
      if (kind == FileKind.image) {
        if (local != null) {
          fileBytes = await local.readAsBytes();
        } else {
          final bytes = await media.bytes(Urls.raw(repoRef, ref, entry.path));
          fileBytes = bytes;
        }
        if (currentFile?.path != entry.path) return;
        if (fileBytes == null) fileError = '图片加载失败';
      } else if (local != null) {
        if (currentFile?.path != entry.path) return;
        fileText = await local.readAsString();
        if (kind == FileKind.markdown) fileBlocks = BlockSplitter.split(fileText!);
      } else {
        if (offline) {
          if (currentFile?.path != entry.path) return;
          fileError = '离线模式下无法打开未缓存的文件';
        } else {
          final doc = await chain.loadDoc(repoId: repoId, path: entry.path, ref: ref);
          if (currentFile?.path != entry.path) return;
          if (doc == null) {
            fileError = entry.size > 4 * 1024 * 1024 ? '文件超过 4 MB，请下载后查看' : '文件读取失败';
          } else {
            fileText = doc.markdown;
            if (kind == FileKind.markdown) fileBlocks = BlockSplitter.split(doc.markdown);
          }
        }
      }
    } catch (e) {
      if (currentFile?.path == entry.path) fileError = '$e';
    } finally {
      if (currentFile?.path == entry.path) {
        loadingFile = false;
        notifyListeners();
      }
    }
  }

  // ---- 阅读 ----
  Future<void> openDoc(String id, {String? anchor, bool preferNetwork = true, String? searchText}) async {
    final node = docs[id];
    if (node == null) return;
    currentFolderPath = null;
    currentFile = null;
    fileText = null;
    fileBytes = null;
    fileBlocks = const [];
    fileError = null;
    loadingFile = false;
    currentDocId = id;
    pendingAnchor = anchor;
    pendingSearchText = searchText;
    if (searchText != null && searchText.trim().isNotEmpty) searchJumpSerial++;
    loadingDoc = true;
    readProgress = 0;
    notifyListeners();

    // 整包离线优先：正文直接读解压后的本地文件。
    final local = archive.fileFor(repoId, ref, node.path);
    if (local != null) {
      try {
        final text = await local.readAsString();
        _setDoc(text, source: '离线包');
        docFromCache = true;
        loadingDoc = false;
        notifyListeners();
        return;
      } catch (e) {
        Log.w('archive', '读离线正文失败，回退缓存/网络：$e');
      }
    }

    final cached = await docStore.body(repoId, id);
    if (cached != null) {
      _setDoc(cached.markdown, source: 'cache');
      docFromCache = true;
      loadingDoc = false;
      notifyListeners();
    }

    if (offline && cached != null) {
      loadingDoc = false;
      notifyListeners();
      return;
    }

    final fresh = preferNetwork || cached == null;
    if (fresh && !offline) {
      final latest = await chain.loadDoc(repoId: repoId, path: node.path, ref: ref);
      if (latest != null) {
        docFromCache = false;
        if (cached == null || cached.markdown != latest.markdown) {
          // 自动离线关闭时，阅读只放内存，不把页面写进本地数据库。
          if (config.snapshot.auto) {
            await docStore.putBody(
              repoId: repoId,
              docId: id,
              markdown: latest.markdown,
              sha: node.sha,
              title: titleFromMarkdown(latest.markdown) ?? node.title,
            );
          }
          _setDoc(latest.markdown, source: latest.source);
          if (config.snapshot.auto) await _refreshGraphAfterBody();
        }
      }
    }

    loadingDoc = false;
    notifyListeners();
    unawaited(_prefetchAround(id));
  }

  Future<void> _refreshGraphAfterBody() async {
    await _loadCachedBodies();
    notifyListeners();
  }

  void _setDoc(String markdown, {required String source}) {
    currentMarkdown = markdown;
    currentSource = source;
    blocks = BlockSplitter.split(markdown);
    outline = BlockSplitter.outline(markdown)
        .map((h) => OutlineItem(level: h.level, text: h.text, anchor: h.anchor))
        .toList();
    final score = QualityDetector.score(markdown);
    quality = score.level;
    Log.i('doc', '正文就绪 ${currentDocId ?? '-'}（${blocks.length} 块 / ${markdown.length} 字 / 来源 $source）');

    final id = currentDocId;
    if (id != null) {
      final node = docs[id];
      if (node != null) {
        final title = titleFromMarkdown(markdown);
        if (title != null && title != node.title) {
          docs[id] = node.copyWith(title: title, quality: score.level, qualityScore: score.score);
          repoTree = _buildRepoTree();
        } else if (node.quality != score.level) {
          docs[id] = node.copyWith(quality: score.level, qualityScore: score.score);
        }
      }
    }
  }

  Future<void> _prefetchAround(String id) async {
    // 页面默认不落盘：只有开启自动离线时才预取相邻正文和图片。
    if (!config.prefetch.enabled || !config.snapshot.auto) return;
    final targets = <String>{
      if (nav.nextOf(id) != null) nav.nextOf(id)!,
      if (nav.prevOf(id) != null) nav.prevOf(id)!,
      ...nav.related(id, k: 4),
      ...(nav.adjacency[id] ?? const <String>[]),
    }..remove(id);

    for (final t in targets) {
      final node = docs[t];
      if (node == null) continue;
      prefetch.enqueue(
        'doc:$t',
        () async {
          if (await docStore.body(repoId, t) != null) return;
          final doc = await chain.loadDoc(repoId: repoId, path: node.path, ref: ref);
          if (doc != null) {
            await docStore.putBody(
              repoId: repoId,
              docId: t,
              markdown: doc.markdown,
              sha: node.sha,
              title: titleFromMarkdown(doc.markdown) ?? node.title,
            );
          }
        },
        priority: t == nav.nextOf(id) ? 1 : 2,
      );
    }

    final markdown = currentMarkdown;
    if (markdown != null) {
      for (final link in LinkScanner.scan(markdown)) {
        if (!link.isImage) continue;
        final resolved = LinkResolver(
          owner: repoRef.owner,
          repo: repoRef.repo,
          index: treeIndex!,
          pathToDocId: _pathToDocId(),
        ).resolve(docs[id]!.path, link.href, fromDocId: id);
        final path = resolved.path;
        if (path == null) continue;
        final url = Urls.raw(repoRef, ref, path);
        prefetch.enqueue('img:$url', () => media.bytes(url).then((_) {}), priority: 0);
      }
    }
  }

  void saveScroll(double progress) {
    if (currentDocId == null) return;
    readProgress = progress.clamp(0, 1);
    unawaited(
      docStore.saveReading(
        repoId: repoId,
        docId: currentDocId!,
        progress: readProgress,
        scrollOffset: readProgress,
      ),
    );
  }

  // ---- 刷新 / 同步 ----
  Future<void> refresh({bool forceNetwork = true}) async {
    if (syncing) return;
    phase = hasTree ? phase : BootPhase.networkLoading;
    notifyListeners();
    final ok = await _fetchTree(forceNetwork: forceNetwork && connectivity.online && !manualOffline);
    if (ok) {
      await openDoc(currentDocId ?? '', preferNetwork: true);
      phase = BootPhase.ready;
    } else {
      phase = hasTree ? BootPhase.degraded : BootPhase.failed;
    }
    notifyListeners();
  }

  Future<void> _maybeAutoSync() async {
    if (!config.launch.autoSyncOnLocal) return;
    if (connectivity.offline) return;
    if (config.launch.autoSyncWifiOnly) {
      try {
        final results = await Connectivity().checkConnectivity();
        final wifi = results.contains(ConnectivityResult.wifi) || results.contains(ConnectivityResult.ethernet);
        if (!wifi) {
          Log.i('sync', '仅 WiFi 同步已开启，蜂窝下推迟');
          return;
        }
      } catch (_) {}
    }
    await _syncFromNetwork(quiet: true);
  }

  /// 网络拿新树 → 只拉 sha 变了的正文 → 全部成功再替换本地树。
  /// 顺序反过来会出现"树已更新但正文缺失"的窗口，本地优先模式下等于白屏。
  Future<SyncReport?> _syncFromNetwork({required bool quiet}) async {
    if (syncing) return null;
    final previous = treeSnapshot;
    if (!quiet) {
      syncing = true;
      syncProgress = const SyncProgress(done: 0, total: 1, bytes: 0, label: '检查更新…');
      notifyListeners();
    }

    try {
      final result = await chain.loadTree(
        repoId: repoId,
        branch: ref.isEmpty ? null : ref,
        forceNetwork: true,
      );
      final latest = result.snapshot;
      if (previous != null && previous.treeSha.isNotEmpty && latest.treeSha == previous.treeSha && previous.complete) {
        await syncStore.saveState(
          repoId: repoId,
          ref: ref,
          treeSha: latest.treeSha,
          status: 'done',
          detail: '无变化',
        );
        return const SyncReport();
      }

      final engine = SyncEngine(
        chain: chain,
        docs: docStore,
        indexStore: indexStore,
        syncStore: syncStore,
        media: media,
        repoId: repoId,
        repo: repoRef,
      );
      final report = await engine.incremental(
        latest: latest,
        previous: previous,
        onProgress: (p) {
          syncProgress = p;
          notifyListeners();
        },
      );
      if (report.canceled) return report;

      await indexStore.saveTree(repoId, latest);
      sourceLabel = result.label;
      await _applyTree(latest, fromCache: false);
      return report;
    } catch (e) {
      Log.w('sync', '同步失败：$e');
      await syncStore.saveState(
        repoId: repoId,
        ref: ref,
        treeSha: previous?.treeSha ?? '',
        status: 'failed',
        detail: '$e',
      );
      return null;
    } finally {
      if (!quiet) {
        syncing = false;
        syncProgress = null;
        notifyListeners();
      }
    }
  }

  /// 手动"立即同步"（设置页/顶部入口）。
  Future<SyncReport?> syncNow() => _syncFromNetwork(quiet: false);

  /// 手动"保存离线副本"。
  Future<SyncReport?> saveSnapshot(SnapshotScope scope) async {
    final tree = treeSnapshot;
    final id = currentDocId;
    if (tree == null) return null;
    if (scope == SnapshotScope.repo) {
      return _saveRepoArchive();
    }

    final targets = <String>{};
    switch (scope) {
      case SnapshotScope.doc:
        if (id != null) targets.add(id);
      case SnapshotScope.dir:
        final dir = id == null ? '' : (docs[id]?.dir ?? '');
        targets.addAll(docs.keys.where((k) => docs[k]!.dir == dir));
      case SnapshotScope.repo:
        targets.addAll(docs.keys);
    }
    if (targets.isEmpty) return null;

    syncing = true;
    syncProgress = SyncProgress(done: 0, total: targets.length, bytes: 0, label: '准备保存');
    notifyListeners();
    try {
      final engine = SyncEngine(
        chain: chain,
        docs: docStore,
        indexStore: indexStore,
        syncStore: syncStore,
        media: media,
        repoId: repoId,
        repo: repoRef,
      );
      final report = await engine.snapshot(
        tree: tree,
        docIds: targets,
        onProgress: (p) {
          syncProgress = p;
          notifyListeners();
        },
      );
      cachedDocCount = await docStore.cachedBodyCount(repoId);
      return report;
    } finally {
      syncing = false;
      syncProgress = null;
      notifyListeners();
    }
  }

  /// 整库离线：直接下载 GitHub archive zip（走镜像）并解压，图片/附件一并带上。
  Future<SyncReport> _saveRepoArchive() async {
    if (repoId.isEmpty || ref.isEmpty) {
      return const SyncReport(failed: 1);
    }
    syncing = true;
    syncProgress = const SyncProgress(done: 0, total: 0, bytes: 0, label: '准备下载离线仓库…');
    notifyListeners();
    try {
      final result = await archive.ensure(
        repo: repoRef,
        repoId: repoId,
        ref: ref,
        onProgress: (received, total) {
          syncProgress = SyncProgress(done: 0, total: 0, bytes: received, label: '下载离线仓库…');
          notifyListeners();
        },
        onStatus: (text) {
          syncProgress = SyncProgress(
            done: 0,
            total: 0,
            bytes: syncProgress?.bytes ?? 0,
            label: text,
          );
          notifyListeners();
        },
      );
      Log.i('archive', '离线仓库就绪：${result.files} 个文件，${result.cached ? '已存在' : '${result.bytes} 字节'}');
      return SyncReport(updated: docs.length, failed: 0, bytes: result.bytes);
    } catch (e, st) {
      Log.e('archive', '整库离线失败', e, st);
      return SyncReport(failed: 1);
    } finally {
      syncing = false;
      syncProgress = null;
      notifyListeners();
    }
  }

  SnapshotEstimate estimate(SnapshotScope scope) {
    final tree = treeSnapshot;
    final id = currentDocId;
    if (tree == null) return const SnapshotEstimate(docs: 0, images: 0, bytes: 0);
    if (scope == SnapshotScope.repo) {
      return SnapshotEstimate(
        docs: docs.length,
        images: tree.entries.where((e) => e.isImage).length,
        bytes: tree.entries.fold<int>(0, (sum, e) => sum + e.size),
      );
    }
    final dir = id == null ? '' : (docs[id]?.dir ?? '');
    var docCount = 0;
    var bytes = 0;
    for (final node in docs.values) {
      final inScope = switch (scope) {
        SnapshotScope.doc => node.id == id,
        SnapshotScope.dir => node.dir == dir,
        SnapshotScope.repo => true,
      };
      if (!inScope) continue;
      docCount++;
      bytes += node.bytes;
    }
    var images = 0;
    final docDir = id == null ? '' : (docs[id]?.dir ?? '');
    for (final e in tree.entries) {
      if (!e.isImage) continue;
      final inScope = switch (scope) {
        SnapshotScope.doc => e.dir == docDir,
        SnapshotScope.dir => e.dir == dir,
        SnapshotScope.repo => true,
      };
      if (!inScope) continue;
      images++;
      bytes += e.size;
    }
    return SnapshotEstimate(docs: docCount, images: images, bytes: bytes);
  }

  // ---- 收藏 / 笔记 / 搜索 ----
  Future<bool> isFavorite(String id) => docStore.isFavorite(repoId, id);

  Future<void> toggleFavorite(String id) async {
    await docStore.toggleFavorite(repoId, id);
    notifyListeners();
  }

  Future<List<String>> favorites() => docStore.favorites(repoId);

  Future<List<String>> recent() => docStore.recentDocs(repoId);

  Future<List<({int id, String body, DateTime updatedAt})>> notes(String id) => docStore.notes(repoId, id);

  Future<void> addNote(String id, String body) async {
    await docStore.addNote(repoId: repoId, docId: id, body: body);
    notifyListeners();
  }

  Future<void> deleteNote(int noteId) async {
    await docStore.deleteNote(noteId);
    notifyListeners();
  }

  Future<List<SearchHit>> search(String query) => docStore.search(repoId: repoId, query: query);

  // ---- 配置变更 ----
  Future<void> reloadWithConfig() async {
    final next = config;
    final nextRepo = RepoRef.tryParse(next.repo.url);
    chain.config = next;
    media.persistToDisk = next.snapshot.auto;

    if (nextRepo == null || !nextRepo.isConfigured) {
      // 用户清空了仓库：回到欢迎页，而不是继续拿旧仓库发请求
      repoRef = RepoRef.none;
      repoId = '';
      _autoSnapFor = '';
      docs = {};
      treeSnapshot = null;
      nav = NavGraph.empty;
      repoTree = RepoTree.empty;
      currentDocId = null;
      currentFolderPath = null;
      currentFile = null;
      fileText = null;
      fileBytes = null;
      fileError = null;
      currentMarkdown = null;
      phase = BootPhase.idle;
      warning = '尚未选择资料库';
      notifyListeners();
      return;
    }

    if (nextRepo.fullName != repoId || next.repo.branch.trim() != ref) {
      repoId = nextRepo.fullName;
      repoRef = nextRepo;
      _autoSnapFor = '';
      chain.useRepo(nextRepo);
      docs = {};
      treeSnapshot = null;
      treeIndex = null;
      nav = NavGraph.empty;
      repoTree = RepoTree.empty;
      currentDocId = null;
      currentFolderPath = null;
      currentFile = null;
      fileText = null;
      fileBytes = null;
      fileError = null;
      currentMarkdown = null;
      ref = next.repo.branch.trim();
    }
    // 旧 boot 还在跑时直接调用 boot() 会共享同一个 Future，分支/仓库切换
    // 看起来就像没生效；先等它收尾，再按新配置重新拉一次。
    final running = _bootInFlight;
    if (running != null) {
      try {
        await running;
      } catch (_) {}
    }
    await boot();
  }

  Future<List<String>> branches() async {
    final target = RepoRef.tryParse(config.repo.url) ?? repoRef;
    if (!target.isConfigured) return const [];
    return chain.repoApi.branches(target);
  }

  // ---- 离线资料库（切换不删数据） ----

  /// 重新聚合本机已有离线数据的仓库清单。
  Future<void> refreshLibraries() async {
    try {
      libraryList = await libraryStore.list();
    } catch (e) {
      Log.w('library', '列资料库失败：$e');
    }
    notifyListeners();
  }

  /// 切到另一个本地已有的资料库：只改当前指向，旧库的数据原样保留。
  Future<void> switchLibrary(LibraryInfo lib) async {
    final url = lib.url.isNotEmpty ? lib.url : 'https://github.com/${lib.id}';
    await configStore.update((c) => c.copyWith(repo: c.repo.copyWith(url: url)));
    await reloadWithConfig();
    await refreshLibraries();
  }

  /// 删除某个库的全部本地数据；删的是当前库时回到欢迎页。
  Future<void> deleteLibrary(LibraryInfo lib) async {
    await libraryStore.purge(lib.id);
    Log.i('library', '已删除离线库 ${lib.id}');
    if (lib.id == repoId) {
      await configStore.update((c) => c.copyWith(repo: c.repo.copyWith(url: '')));
      await reloadWithConfig();
    }
    await refreshLibraries();
  }

  /// 导出为 zip：正文 + 图片 + manifest。
  Future<File> exportLibrary(LibraryInfo lib) {
    final exporter = LibraryExporter(
      attachmentsDir: paths.attachmentsDir,
      appVersion: '1.0.2',
    );
    return _export(exporter, lib);
  }

  Future<File> _export(LibraryExporter exporter, LibraryInfo lib) async {
    final bodies = await libraryStore.bodies(lib.id);
    final docs = await libraryStore.docs(lib.id);
    final atts = await libraryStore.attachments(lib.id);
    return exporter.export(lib: lib, bodies: bodies, docs: docs, attachments: atts);
  }

  /// 手动离线：不碰网络，只读本地缓存。
  void setManualOffline(bool value) {
    if (manualOffline == value) return;
    manualOffline = value;
    offline = value || connectivity.offline;
    if (value) {
      sourceLabel = '离线缓存';
      if (hasTree) phase = BootPhase.degraded;
    } else {
      if (hasTree) phase = BootPhase.ready;
      if (connectivity.online) unawaited(refresh());
    }
    Log.i('net', value ? '进入离线模式' : '退出离线模式');
    notifyListeners();
  }

  /// 设置里刚打开"自动离线库"时立刻跑一次，不用等下次启动。
  Future<void> autoSnapshotNow() async {
    if (offline || docs.isEmpty) return;
    _autoSnapFor = '';
    _autoSnapshotAfterBoot();
  }

  /// 自动离线库：boot 完成后在后台把整库存下来，失败不打扰用户。
  void _autoSnapshotAfterBoot() {
    if (!config.snapshot.auto) return;
    if (offline) return;
    if (docs.isEmpty) return;
    if (_autoSnapFor == repoId) return;
    _autoSnapFor = repoId;
    unawaited(() async {
      try {
        final cached = await docStore.cachedBodyCount(repoId);
        if (cached >= docs.length) {
          Log.i('snap', '自动离线：$repoId 已完整（$cached 篇）');
          return;
        }
        Log.i('snap', '自动离线开始：$repoId（已缓存 $cached/${docs.length}）');
        await saveSnapshot(SnapshotScope.repo);
        await refreshLibraries();
      } catch (e) {
        Log.w('snap', '自动离线失败：$e');
      }
    }());
  }

  void setOffline(bool value) {
    if (offline == value) return;
    offline = value;
    if (offline && hasTree) {
      phase = BootPhase.degraded;
    } else if (!offline && phase == BootPhase.degraded) {
      phase = BootPhase.ready;
    }
    notifyListeners();
  }

  void setSourceLabel(String label) {
    sourceLabel = label;
    notifyListeners();
  }

  void updateSyncProgress(SyncProgress? p) {
    syncProgress = p;
    notifyListeners();
  }

  @override
  void dispose() {
    _sinceLaunch.stop();
    super.dispose();
  }
}
