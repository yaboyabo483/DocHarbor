import 'dart:convert';

/// 启动模式：在线优先 / 本地优先。
enum LaunchMode {
  online,
  local;

  static LaunchMode parse(Object? raw, {LaunchMode fallback = LaunchMode.online}) {
    switch (raw) {
      case 'local':
      case 'localFirst':
        return LaunchMode.local;
      case 'online':
      case 'onlineFirst':
        return LaunchMode.online;
      default:
        return fallback;
    }
  }

  String get wire => name;
}

class MirrorConfig {
  const MirrorConfig({required this.label, required this.tpl, this.enabled = true});

  final String label;

  /// 模板占位符：{mirror} {owner} {repo} {branch} {path}
  final String tpl;
  final bool enabled;

  MirrorConfig copyWith({String? label, String? tpl, bool? enabled}) => MirrorConfig(
        label: label ?? this.label,
        tpl: tpl ?? this.tpl,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {'label': label, 'tpl': tpl, 'enabled': enabled};

  factory MirrorConfig.fromJson(Map<String, dynamic> j) => MirrorConfig(
        label: _str(j['label'], '镜像'),
        tpl: _str(j['tpl'], ''),
        enabled: _bool(j['enabled'], true),
      );
}

class RepoConfig {
  const RepoConfig({required this.url, this.branch = '', this.token = '', this.saved = const []});

  final String url;

  /// 空串表示"自动探测"，不写死 main。
  final String branch;

  /// 可选 GitHub PAT：未登录 60 次/小时，填了 5000 次/小时。
  final String token;

  /// 常用在线仓库；url 是当前仓库，这里保存可随时切换的其它仓库。
  final List<String> saved;

  RepoConfig copyWith({String? url, String? branch, String? token, List<String>? saved}) =>
      RepoConfig(
        url: url ?? this.url,
        branch: branch ?? this.branch,
        token: token ?? this.token,
        saved: saved ?? this.saved,
      );

  Map<String, dynamic> toJson() => {'url': url, 'branch': branch, 'token': token, 'saved': saved};

  factory RepoConfig.fromJson(Map<String, dynamic> j) => RepoConfig(
        url: _str(j['url'], ''),
        branch: _str(j['branch'], ''),
        token: _str(j['token'], ''),
        saved: _strList(j['saved'], const []),
      );
}

class BrowseConfig {
  const BrowseConfig({this.lenient = false, this.downloadDir = ''});

  /// 宽容模式：目录显示仓库全部文件，而不只是 README 文章。
  final bool lenient;

  /// 下载保存目录；空串 = 平台默认（桌面 Downloads/DocHarbor，
  /// Android Download/DocHarbor）。
  final String downloadDir;

  BrowseConfig copyWith({bool? lenient, String? downloadDir}) => BrowseConfig(
        lenient: lenient ?? this.lenient,
        downloadDir: downloadDir ?? this.downloadDir,
      );

  Map<String, dynamic> toJson() => {'lenient': lenient, 'downloadDir': downloadDir};

  factory BrowseConfig.fromJson(Map<String, dynamic> j) => BrowseConfig(
        lenient: _bool(j['lenient'], false),
        downloadDir: _str(j['downloadDir'], ''),
      );
}

class LaunchConfig {
  const LaunchConfig({
    this.mode = LaunchMode.online,
    this.autoSyncOnLocal = true,
    this.autoSyncWifiOnly = true,
  });

  final LaunchMode mode;

  /// 仅本地优先模式可见：打开本地库时若联网则后台增量同步。
  final bool autoSyncOnLocal;
  final bool autoSyncWifiOnly;

  LaunchConfig copyWith({
    LaunchMode? mode,
    bool? autoSyncOnLocal,
    bool? autoSyncWifiOnly,
  }) =>
      LaunchConfig(
        mode: mode ?? this.mode,
        autoSyncOnLocal: autoSyncOnLocal ?? this.autoSyncOnLocal,
        autoSyncWifiOnly: autoSyncWifiOnly ?? this.autoSyncWifiOnly,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.wire,
        'autoSyncOnLocal': autoSyncOnLocal,
        'autoSyncWifiOnly': autoSyncWifiOnly,
      };

  factory LaunchConfig.fromJson(Map<String, dynamic> j) => LaunchConfig(
        mode: LaunchMode.parse(j['mode']),
        autoSyncOnLocal: _bool(j['autoSyncOnLocal'], true),
        autoSyncWifiOnly: _bool(j['autoSyncWifiOnly'], true),
      );
}

class AccelConfig {
  const AccelConfig({
    this.enabled = true,
    this.intervalMin = 60,
    this.concurrency = 16,
    this.timeoutMs = 8000,
    this.popupAfterTest = true,
    this.manualIp = '',
    this.userHostsUrl = '',
    this.chinazEnabled = true,
    this.fallbackOrder = const ['main', 'branch', 'fork', 'mirror', 'cache'],
    this.mirrors = const [],
  });

  final bool enabled;
  final int intervalMin;

  /// 并发上限，运行时再夹到 16。
  final int concurrency;
  final int timeoutMs;

  /// 测速完成后是否弹节点选择框（默认开）。
  final bool popupAfterTest;

  /// 非空时用户锁定该 IP，测速结果只记录不切换。
  final String manualIp;
  final String userHostsUrl;
  final bool chinazEnabled;

  /// 源链顺序，可在设置里拖拽调整。
  final List<String> fallbackOrder;
  final List<MirrorConfig> mirrors;

  static List<MirrorConfig> defaultMirrors() => const [
        MirrorConfig(label: 'ghproxy 镜像', tpl: 'https://ghproxy.net/https://github.com/{owner}/{repo}/raw/{branch}/{path}'),
        MirrorConfig(label: 'jsDelivr', tpl: 'https://cdn.jsdelivr.net/gh/{owner}/{repo}@{branch}/{path}', enabled: false),
        MirrorConfig(label: 'raw 直连', tpl: 'https://raw.githubusercontent.com/{owner}/{repo}/{branch}/{path}'),
      ];

  AccelConfig copyWith({
    bool? enabled,
    int? intervalMin,
    int? concurrency,
    int? timeoutMs,
    bool? popupAfterTest,
    String? manualIp,
    String? userHostsUrl,
    bool? chinazEnabled,
    List<String>? fallbackOrder,
    List<MirrorConfig>? mirrors,
  }) =>
      AccelConfig(
        enabled: enabled ?? this.enabled,
        intervalMin: intervalMin ?? this.intervalMin,
        concurrency: concurrency ?? this.concurrency,
        timeoutMs: timeoutMs ?? this.timeoutMs,
        popupAfterTest: popupAfterTest ?? this.popupAfterTest,
        manualIp: manualIp ?? this.manualIp,
        userHostsUrl: userHostsUrl ?? this.userHostsUrl,
        chinazEnabled: chinazEnabled ?? this.chinazEnabled,
        fallbackOrder: fallbackOrder ?? this.fallbackOrder,
        mirrors: mirrors ?? this.mirrors,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'intervalMin': intervalMin,
        'concurrency': concurrency,
        'timeoutMs': timeoutMs,
        'popupAfterTest': popupAfterTest,
        'manualIp': manualIp,
        'userHostsUrl': userHostsUrl,
        'chinazEnabled': chinazEnabled,
        'fallbackOrder': fallbackOrder,
        'mirrors': mirrors.map((m) => m.toJson()).toList(),
      };

  factory AccelConfig.fromJson(Map<String, dynamic> j) {
    final rawMirrors = j['mirrors'];
    final mirrors = rawMirrors is List
        ? rawMirrors
            .whereType<Map>()
            .map((e) => MirrorConfig.fromJson(e.cast<String, dynamic>()))
            .where((m) => m.tpl.isNotEmpty)
            .toList()
        : <MirrorConfig>[];
    return AccelConfig(
      enabled: _bool(j['enabled'], true),
      intervalMin: _int(j['intervalMin'], 60).clamp(5, 24 * 60),
      concurrency: _int(j['concurrency'], 16).clamp(1, 16),
      timeoutMs: _int(j['timeoutMs'], 8000).clamp(1500, 30000),
      popupAfterTest: _bool(j['popupAfterTest'], true),
      manualIp: _str(j['manualIp'], ''),
      userHostsUrl: _str(j['userHostsUrl'], ''),
      chinazEnabled: _bool(j['chinazEnabled'], true),
      fallbackOrder: _strList(j['fallbackOrder'], const ['main', 'branch', 'fork', 'mirror', 'cache']),
      mirrors: mirrors.isEmpty ? AccelConfig.defaultMirrors() : mirrors,
    );
  }
}

class ForkConfig {
  const ForkConfig({this.enabled = true, this.count = 5, this.similarity = 0.6});

  final bool enabled;
  final int count;

  /// 根级条目相似度阈值，低于阈值要用户确认才接管。
  final double similarity;

  ForkConfig copyWith({bool? enabled, int? count, double? similarity}) => ForkConfig(
        enabled: enabled ?? this.enabled,
        count: count ?? this.count,
        similarity: similarity ?? this.similarity,
      );

  Map<String, dynamic> toJson() => {'enabled': enabled, 'count': count, 'similarity': similarity};

  factory ForkConfig.fromJson(Map<String, dynamic> j) => ForkConfig(
        enabled: _bool(j['enabled'], true),
        count: _int(j['count'], 5).clamp(1, 20),
        similarity: _double(j['similarity'], 0.6).clamp(0.0, 1.0),
      );
}

class PrefetchConfig {
  const PrefetchConfig({this.enabled = true, this.wifiConcurrency = 4, this.cellConcurrency = 2, this.queueMax = 20});

  final bool enabled;
  final int wifiConcurrency;
  final int cellConcurrency;
  final int queueMax;

  PrefetchConfig copyWith({bool? enabled, int? wifiConcurrency, int? cellConcurrency, int? queueMax}) =>
      PrefetchConfig(
        enabled: enabled ?? this.enabled,
        wifiConcurrency: wifiConcurrency ?? this.wifiConcurrency,
        cellConcurrency: cellConcurrency ?? this.cellConcurrency,
        queueMax: queueMax ?? this.queueMax,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'wifiConcurrency': wifiConcurrency,
        'cellConcurrency': cellConcurrency,
        'queueMax': queueMax,
      };

  factory PrefetchConfig.fromJson(Map<String, dynamic> j) => PrefetchConfig(
        enabled: _bool(j['enabled'], true),
        wifiConcurrency: _int(j['wifiConcurrency'], 4).clamp(1, 8),
        cellConcurrency: _int(j['cellConcurrency'], 2).clamp(1, 4),
        queueMax: _int(j['queueMax'], 20).clamp(4, 50),
      );
}

class CacheConfig {
  const CacheConfig({this.ttlMin = 30, this.maxMb = 512});

  final int ttlMin;
  final int maxMb;

  CacheConfig copyWith({int? ttlMin, int? maxMb}) =>
      CacheConfig(ttlMin: ttlMin ?? this.ttlMin, maxMb: maxMb ?? this.maxMb);

  Map<String, dynamic> toJson() => {'ttlMin': ttlMin, 'maxMb': maxMb};

  factory CacheConfig.fromJson(Map<String, dynamic> j) => CacheConfig(
        ttlMin: _int(j['ttlMin'], 30).clamp(1, 7 * 24 * 60),
        maxMb: _int(j['maxMb'], 512).clamp(64, 8192),
      );
}

class SnapshotConfig {
  const SnapshotConfig({this.scope = 'doc', this.maxMb = 0, this.auto = false});

  final String scope;

  /// 0 = 不设上限（只受磁盘空间限制）；正数才做体积拦截。
  final int maxMb;

  /// 自动离线库：打开资料库后在后台把整库正文与图片存到本地。
  final bool auto;

  bool get unlimited => maxMb <= 0;

  SnapshotConfig copyWith({String? scope, int? maxMb, bool? auto}) => SnapshotConfig(
        scope: scope ?? this.scope,
        maxMb: maxMb ?? this.maxMb,
        auto: auto ?? this.auto,
      );

  Map<String, dynamic> toJson() => {'scope': scope, 'maxMb': maxMb, 'auto': auto};

  factory SnapshotConfig.fromJson(Map<String, dynamic> j) => SnapshotConfig(
        scope: _str(j['scope'], 'doc'),
        maxMb: _int(j['maxMb'], 0).clamp(0, 1024 * 1024),
        auto: _bool(j['auto'], false),
      );
}

class UiConfig {
  const UiConfig({
    this.theme = 'system',
    this.fontFamily = 'sans',
    this.fontSize = 16,
    this.lineHeight = 1.75,
    this.qualityBadges = true,
    this.reduceMotion = false,
  });

  /// system / light / dark
  final String theme;

  /// sans / serif
  final String fontFamily;
  final double fontSize;
  final double lineHeight;
  final bool qualityBadges;
  final bool reduceMotion;

  UiConfig copyWith({
    String? theme,
    String? fontFamily,
    double? fontSize,
    double? lineHeight,
    bool? qualityBadges,
    bool? reduceMotion,
  }) =>
      UiConfig(
        theme: theme ?? this.theme,
        fontFamily: fontFamily ?? this.fontFamily,
        fontSize: fontSize ?? this.fontSize,
        lineHeight: lineHeight ?? this.lineHeight,
        qualityBadges: qualityBadges ?? this.qualityBadges,
        reduceMotion: reduceMotion ?? this.reduceMotion,
      );

  Map<String, dynamic> toJson() => {
        'theme': theme,
        'fontFamily': fontFamily,
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'qualityBadges': qualityBadges,
        'reduceMotion': reduceMotion,
      };

  factory UiConfig.fromJson(Map<String, dynamic> j) => UiConfig(
        theme: const ['system', 'light', 'dark'].contains(_str(j['theme'], 'system'))
            ? _str(j['theme'], 'system')
            : 'system',
        fontFamily: _str(j['fontFamily'], 'sans'),
        fontSize: _double(j['fontSize'], 16).clamp(12, 24),
        lineHeight: _double(j['lineHeight'], 1.75).clamp(1.2, 2.4),
        qualityBadges: _bool(j['qualityBadges'], true),
        reduceMotion: _bool(j['reduceMotion'], false),
      );
}

/// 全部可配置项的唯一来源；解析永不抛异常（脏配置也要能启动）。
class AppConfig {
  const AppConfig({
    this.version = currentVersion,
    this.repo = const RepoConfig(url: ''),
    this.launch = const LaunchConfig(),
    this.browse = const BrowseConfig(),
    this.accel = const AccelConfig(),
    this.fork = const ForkConfig(),
    this.prefetch = const PrefetchConfig(),
    this.cache = const CacheConfig(),
    this.snapshot = const SnapshotConfig(),
    this.ui = const UiConfig(),
  });

  static const int currentVersion = 1;

  /// 出厂不内置任何仓库：资料库由用户首次启动时自己填，产品不带"默认站"。
  static const String defaultRepoUrl = '';

  final int version;
  final RepoConfig repo;
  final LaunchConfig launch;
  final BrowseConfig browse;
  final AccelConfig accel;
  final ForkConfig fork;
  final PrefetchConfig prefetch;
  final CacheConfig cache;
  final SnapshotConfig snapshot;
  final UiConfig ui;

  factory AppConfig.defaults() => AppConfig(
        accel: AccelConfig(mirrors: AccelConfig.defaultMirrors()),
      );

  AppConfig copyWith({
    int? version,
    RepoConfig? repo,
    LaunchConfig? launch,
    BrowseConfig? browse,
    AccelConfig? accel,
    ForkConfig? fork,
    PrefetchConfig? prefetch,
    CacheConfig? cache,
    SnapshotConfig? snapshot,
    UiConfig? ui,
  }) =>
      AppConfig(
        version: version ?? this.version,
        repo: repo ?? this.repo,
        launch: launch ?? this.launch,
        browse: browse ?? this.browse,
        accel: accel ?? this.accel,
        fork: fork ?? this.fork,
        prefetch: prefetch ?? this.prefetch,
        cache: cache ?? this.cache,
        snapshot: snapshot ?? this.snapshot,
        ui: ui ?? this.ui,
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'repo': repo.toJson(),
        'launch': launch.toJson(),
        'browse': browse.toJson(),
        'accel': accel.toJson(),
        'fork': fork.toJson(),
        'prefetch': prefetch.toJson(),
        'cache': cache.toJson(),
        'snapshot': snapshot.toJson(),
        'ui': ui.toJson(),
      };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory AppConfig.fromJson(Map<String, dynamic> j) => AppConfig(
        version: _int(j['version'], currentVersion),
        repo: RepoConfig.fromJson(_map(j['repo'])),
        launch: LaunchConfig.fromJson(_map(j['launch'])),
        browse: BrowseConfig.fromJson(_map(j['browse'])),
        accel: AccelConfig.fromJson(_map(j['accel'])),
        fork: ForkConfig.fromJson(_map(j['fork'])),
        prefetch: PrefetchConfig.fromJson(_map(j['prefetch'])),
        cache: CacheConfig.fromJson(_map(j['cache'])),
        snapshot: SnapshotConfig.fromJson(_map(j['snapshot'])),
        ui: UiConfig.fromJson(_map(j['ui'])),
      );

  /// 容错解码：任何一层坏掉都只影响该层；整串非法返回默认值。
  static AppConfig decode(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return AppConfig.defaults();
      return AppConfig.fromJson(decoded.cast<String, dynamic>());
    } catch (_) {
      return AppConfig.defaults();
    }
  }
}

// ---- 容错读取工具（脏 JSON 的唯一入口）----
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

String _str(Object? v, String fallback) => v is String && v.trim().isNotEmpty ? v : fallback;

int _int(Object? v, int fallback) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? fallback;
  return fallback;
}

double _double(Object? v, double fallback) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? fallback;
  return fallback;
}

bool _bool(Object? v, bool fallback) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.toLowerCase();
    if (s == 'true' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == '0' || s == 'no') return false;
  }
  return fallback;
}

List<String> _strList(Object? v, List<String> fallback) {
  if (v is! List) return fallback;
  final out = v.whereType<String>().map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  return out.isEmpty ? fallback : out;
}
