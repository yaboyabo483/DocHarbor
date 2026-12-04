import '../../domain/models/repo_ref.dart';
import '../../domain/models/tree_snapshot.dart';
import '../config/config_model.dart';
import '../io/logging.dart';
import '../net/errors.dart';
import '../net/github/contents_api.dart';
import '../net/github/html_scrape.dart';
import '../net/github/raw_source.dart';
import '../net/github/repo_api.dart';
import '../net/github/trees_api.dart';
import '../store/db.dart';
import '../store/index_store.dart';
import '../store/meta_store.dart';

class ChainTree {
  const ChainTree({
    required this.snapshot,
    required this.repo,
    required this.trail,
    this.warning,
  });

  final TreeSnapshot snapshot;
  final RepoRef repo;

  /// 依次尝试过的层，UI 顶部标签展示 trail.last。
  final List<String> trail;
  final String? warning;

  String get label => trail.isEmpty ? snapshot.sourceLabel : trail.last;
}

class ChainDoc {
  const ChainDoc({required this.markdown, required this.source, this.sha = ''});

  final String markdown;
  final String source;
  final String sha;
}

typedef ForkConfirm = Future<bool> Function(ForkInfo fork, double similarity);

/// 源链（§5.6）+ 文件树降级矩阵（§3.1）。
/// 顺序：主库各层 → fork（相似度闸门）→ 本地快照；镜像只接管正文/附件。
class SourceChain {
  SourceChain({
    required this.repo,
    required this.trees,
    required this.contents,
    required this.html,
    required this.repoApi,
    required this.raw,
    required this.config,
    required this.store,
    required this.indexStore,
    this.confirmFork,
  }) : _active = repo;

  RepoRef repo;
  RepoRef _active;
  RepoRef get activeRepo => _active;

  /// 用户换仓库/首次填写时切换目标，避免重建整条链。
  void useRepo(RepoRef ref) {
    repo = ref;
    _active = ref;
    _trail.clear();
  }

  final TreesApi trees;
  final ContentsApi contents;
  final HtmlScrapeApi html;
  final RepoApi repoApi;
  final RawSource raw;

  /// 可变更：设置页改镜像/阈值后无需重建整条链。
  AppConfig config;
  final Store store;
  final IndexStore indexStore;
  final ForkConfirm? confirmFork;

  final List<String> _trail = [];

  Future<ChainTree> loadTree({
    required String repoId,
    String? branch,
    bool forceNetwork = false,
  }) async {
    _trail.clear();
    final cached = await indexStore.loadTree(repoId);

    if (!forceNetwork && cached != null && cached.entries.isNotEmpty) {
      // 在线优先模式也先给缓存，网络回来再替换；本地优先由编排层决定是否调用本方法。
      Log.d('chain', '命中树缓存 ${cached.entries.length} 条');
    }

    final result = await _tryRepo(_active, branch: branch, repoId: repoId, allowFork: true);
    if (result != null) return result;

    if (cached != null && cached.entries.isNotEmpty) {
      _trail.add('cache');
      return ChainTree(
        snapshot: TreeSnapshot(
          ref: cached.ref,
          entries: cached.entries,
          fetchedAt: cached.fetchedAt,
          source: 'cache',
          treeSha: cached.treeSha,
          complete: cached.complete,
        ),
        repo: _active,
        trail: List<String>.of(_trail),
        warning: '网络不可用，已回落实地缓存',
      );
    }
    throw GhUnreachable('所有源与本地缓存都不可用');
  }

  Future<ChainTree?> _tryRepo(
    RepoRef target, {
    String? branch,
    required String repoId,
    required bool allowFork,
  }) async {
    final refs = await _candidateRefs(target, branch);

    for (var i = 0; i < refs.length; i++) {
      final ref = refs[i];
      final etagKey = 'tree_etag:${target.fullName}:$ref';
      final etag = i == 0 ? await store.meta(etagKey) : null;
      try {
        final fetched = await trees.fetch(target, ref, etag: etag);
        if (fetched.notModified) {
          final cached = await indexStore.loadTree(repoId, ref: ref);
          if (cached != null) {
            _trail.add('trees:304');
            return ChainTree(snapshot: cached, repo: target, trail: List<String>.of(_trail));
          }
        }
        final snap = fetched.snapshot;
        if (snap != null && snap.complete) {
          if (fetched.etag != null) await store.setMeta(etagKey, fetched.etag!);
          _trail.add('trees:$ref');
          _active = target;
          return ChainTree(snapshot: snap, repo: target, trail: List<String>.of(_trail));
        }
        if (snap != null) {
          _trail.add('trees-partial:$ref');
          final full = await _contentsOrHtml(target, ref, repoId);
          if (full != null) return full;
        }
      } catch (e) {
        _trail.add('trees:$ref ✗');
        Log.w('chain', 'Trees 失败 $ref：$e');
      }
    }

    // L3 / L4
    for (final ref in refs.take(1)) {
      final full = await _contentsOrHtml(target, ref, repoId);
      if (full != null) return full;
    }

    if (allowFork && config.fork.enabled) {
      final forkTree = await _tryForks(target, repoId);
      if (forkTree != null) return forkTree;
    }
    return null;
  }

  Future<ChainTree?> _contentsOrHtml(RepoRef target, String ref, String repoId) async {
    try {
      final snap = await contents.fetchRecursive(target, ref);
      if (snap.entries.isNotEmpty) {
        _trail.add('contents:$ref');
        _active = target;
        return ChainTree(snapshot: snap, repo: target, trail: List<String>.of(_trail));
      }
    } catch (e) {
      _trail.add('contents:$ref ✗');
    }
    try {
      final snap = await html.crawl(target, ref);
      if (snap.entries.isNotEmpty) {
        _trail.add('html:$ref');
        _active = target;
        return ChainTree(
          snapshot: snap,
          repo: target,
          trail: List<String>.of(_trail),
          warning: 'API 不可用，目录来自网页解析（无 sha，无法校验更新）',
        );
      }
    } catch (e) {
      _trail.add('html:$ref ✗');
    }
    return null;
  }

  Future<ChainTree?> _tryForks(RepoRef target, String repoId) async {
    final forks = await repoApi.forks(target, count: config.fork.count);
    if (forks.isEmpty) return null;

    final cached = await indexStore.loadTree(repoId);
    final baseSignature = cached == null ? <String>{} : _signatureOf(cached.entries);

    for (final fork in forks) {
      try {
        final meta = await repoApi.meta(fork.ref);
        final snap = await trees.fetch(fork.ref, meta.defaultBranch);
        final tree = snap.snapshot;
        if (tree == null || tree.entries.isEmpty) continue;

        final similarity = baseSignature.isEmpty
            ? 1.0
            : signatureSimilarity(baseSignature, _signatureOf(tree.entries));

        if (similarity < config.fork.similarity) {
          final ok = await (confirmFork?.call(fork, similarity) ?? Future.value(false));
          if (!ok) {
            _trail.add('fork:${fork.ref.repo} 拒绝(${similarity.toStringAsFixed(2)})');
            continue;
          }
        }
        _trail.add('fork:${fork.ref.fullName}@${meta.defaultBranch}');
        _active = fork.ref;
        return ChainTree(
          snapshot: tree,
          repo: fork.ref,
          trail: List<String>.of(_trail),
          warning: '主库不可用，已切换到 fork ${fork.ref.fullName}（相似度 ${(similarity * 100).toStringAsFixed(0)}%）',
        );
      } catch (e) {
        _trail.add('fork:${fork.ref.repo} ✗');
      }
    }
    return null;
  }

  Future<List<String>> _candidateRefs(RepoRef target, String? branch) async {
    if (branch != null && branch.trim().isNotEmpty) return [branch.trim()];
    final refs = <String>[];
    try {
      final meta = await repoApi.meta(target);
      refs.add(meta.defaultBranch);
    } catch (_) {}
    for (final fallback in const ['main', 'master']) {
      if (!refs.contains(fallback)) refs.add(fallback);
    }
    return refs;
  }

  Set<String> _signatureOf(List<TreeEntry> entries) {
    final out = <String>{};
    for (final e in entries) {
      final first = e.path.split('/').first;
      out.add(e.path.contains('/') ? '$first/' : first);
    }
    return out;
  }

  Future<ChainDoc?> loadDoc({
    required String repoId,
    required String path,
    required String ref,
  }) async {
    final doc = await raw.fetchDoc(
      repo: _active,
      ref: ref,
      path: path,
      mirrors: config.accel.mirrors,
    );
    if (doc == null) return null;
    return ChainDoc(markdown: doc.text, source: doc.source, sha: '');
  }
}
