import 'quality.dart';

class TreeEntry {
  const TreeEntry({required this.path, required this.sha, this.size = 0, this.isBlob = true});

  final String path;
  final String sha;
  final int size;
  final bool isBlob;

  String get name {
    final i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  String get dir {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  String get ext {
    final n = name;
    final i = n.lastIndexOf('.');
    return i <= 0 ? '' : n.substring(i + 1).toLowerCase();
  }

  bool get isMarkdown => ext == 'md' || ext == 'markdown';

  bool get isImage => const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg', 'avif'}.contains(ext);

  Map<String, dynamic> toJson() => {'path': path, 'sha': sha, 'size': size, 'blob': isBlob};

  factory TreeEntry.fromJson(Map<String, dynamic> j) => TreeEntry(
        path: j['path'] as String,
        sha: (j['sha'] as String?) ?? '',
        size: (j['size'] as num?)?.toInt() ?? 0,
        isBlob: (j['blob'] as bool?) ?? true,
      );
}

/// 一次解析得到的文件树快照；source 决定 UI 顶部标签显示谁命中了。
class TreeSnapshot {
  const TreeSnapshot({
    required this.ref,
    required this.entries,
    required this.fetchedAt,
    required this.source,
    required this.treeSha,
    this.complete = true,
  });

  final String ref;
  final List<TreeEntry> entries;
  final DateTime fetchedAt;

  /// trees / branch / contents / html / cache
  final String source;
  final String treeSha;
  final bool complete;

  int get blobCount => entries.where((e) => e.isBlob).length;

  String get sourceLabel => switch (source) {
        'trees' => 'Trees API',
        'branch' => '分支探测',
        'contents' => 'Contents 逐层',
        'html' => 'HTML 目录页',
        'cache' => '本地缓存',
        _ => source,
      };

  Map<String, dynamic> toJson() => {
        'ref': ref,
        'treeSha': treeSha,
        'source': source,
        'complete': complete,
        'fetchedAt': fetchedAt.toIso8601String(),
        'entries': entries.map((e) => e.toJson()).toList(),
      };

  factory TreeSnapshot.fromJson(Map<String, dynamic> j) => TreeSnapshot(
        ref: j['ref'] as String? ?? '',
        treeSha: j['treeSha'] as String? ?? '',
        source: j['source'] as String? ?? 'cache',
        complete: j['complete'] as bool? ?? true,
        fetchedAt: DateTime.tryParse(j['fetchedAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        entries: (j['entries'] as List?)
                ?.whereType<Map>()
                .map((e) => TreeEntry.fromJson(e.cast<String, dynamic>()))
                .toList() ??
            const [],
      );
}

/// 文档节点；attachments 是同目录的非 README 文件。
class DocNode {
  const DocNode({
    required this.id,
    required this.path,
    required this.title,
    required this.dir,
    this.sha = '',
    this.bytes = 0,
    this.quality = Quality.ok,
    this.qualityScore = 1,
    this.qualityReason,
    this.attachments = const [],
  });

  /// README 所在目录的规范化路径；根 README = ''。
  final String id;
  final String path;
  final String title;
  final String dir;
  final String sha;
  final int bytes;
  final Quality quality;
  final double qualityScore;
  final String? qualityReason;
  final List<Attachment> attachments;

  bool get isRoot => id.isEmpty;

  String get displayPath => path;

  DocNode copyWith({
    String? title,
    String? sha,
    int? bytes,
    Quality? quality,
    double? qualityScore,
    String? qualityReason,
    List<Attachment>? attachments,
  }) =>
      DocNode(
        id: id,
        path: path,
        title: title ?? this.title,
        dir: dir,
        sha: sha ?? this.sha,
        bytes: bytes ?? this.bytes,
        quality: quality ?? this.quality,
        qualityScore: qualityScore ?? this.qualityScore,
        qualityReason: qualityReason ?? this.qualityReason,
        attachments: attachments ?? this.attachments,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'dir': dir,
        'sha': sha,
        'bytes': bytes,
        'quality': quality.name,
        'qualityScore': qualityScore,
        'qualityReason': qualityReason,
        'attachments': attachments.map((a) => a.toJson()).toList(),
      };
}

class Attachment {
  const Attachment({
    required this.path,
    required this.name,
    required this.kind,
    this.sha = '',
    this.bytes = 0,
    this.localPath,
    this.missing = false,
  });

  final String path;
  final String name;

  /// image / doc / other
  final String kind;
  final String sha;
  final int bytes;
  final String? localPath;
  final bool missing;

  bool get canInline => kind == 'image';

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'kind': kind,
        'sha': sha,
        'bytes': bytes,
        'localPath': localPath,
        'missing': missing,
      };
}
