import 'package:path/path.dart' as p;

import '../../domain/models/nav_graph.dart';
import 'tree_index.dart';

class ScannedLink {
  const ScannedLink({required this.text, required this.href, required this.isImage, this.line = 0});

  final String text;
  final String href;
  final bool isImage;
  final int line;
}

class ResolvedLink {
  const ResolvedLink({
    required this.raw,
    required this.kind,
    this.docId,
    this.anchor,
    this.path,
    this.isAttachment = false,
    this.isFolder = false,
  });

  final String raw;
  final EdgeKind kind;
  final String? docId;
  final String? anchor;

  /// 规范化后的仓库内路径（文档、目录或附件）。
  final String? path;
  final bool isAttachment;

  /// 指向一个没有 README 的目录：交给阅读器显示目录里的文件列表。
  final bool isFolder;

  bool get navigable => kind != EdgeKind.missing && kind != EdgeKind.external;
}

const Set<String> _readmeNames = {'readme.md', 'readme.markdown', 'readme.txt', 'readme'};

/// 扫描 + 解析 markdown 内部链接。纯函数，可直接单测。
class LinkScanner {  /// 围栏代码与行内代码里的 `[x](y)` 不是链接，必须先遮掉，否则会造出假边。
  static String maskCode(String markdown) {
    final out = <String>[];
    var inFence = false;
    String? fence;
    for (final line in markdown.split('\n')) {
      final m = RegExp(r'^\s{0,3}(```+|~~~+)').firstMatch(line);
      if (m != null) {
        final marker = m.group(1)!;
        if (!inFence) {
          inFence = true;
          fence = marker.substring(0, 3);
        } else if (marker.startsWith(fence!)) {
          inFence = false;
          fence = null;
        }
        out.add(' ' * line.length);
        continue;
      }
      if (inFence) {
        out.add(' ' * line.length);
        continue;
      }
      out.add(line.replaceAllMapped(RegExp(r'`[^`]*`'), (mm) => ' ' * mm.group(0)!.length));
    }
    return out.join('\n');
  }

  static List<ScannedLink> scan(String markdown) {
    if (markdown.isEmpty) return const [];
    final masked = maskCode(markdown);
    final result = <ScannedLink>[];

    final defs = <String, String>{};
    for (final m in RegExp(r'^\s{0,3}\[([^\]]+)\]:\s*<?(\S+?)>?(?:\s+.*)?$', multiLine: true)
        .allMatches(masked)) {
      defs[m.group(1)!.trim().toLowerCase()] = m.group(2)!.trim();
    }

    for (final m in RegExp(r'(!?)\[([^\]]*)\]\(\s*<?([^)\s>]*)>?(?:\s+"[^"]*")?\s*\)').allMatches(masked)) {
      final href = (m.group(3) ?? '').trim();
      if (href.isEmpty) continue;
      result.add(
        ScannedLink(
          text: (m.group(2) ?? '').trim(),
          href: href,
          isImage: m.group(1) == '!',
          line: _lineOf(masked, m.start),
        ),
      );
    }

    for (final m in RegExp(r'(!?)\[([^\]]*)\]\[([^\]]*)\]').allMatches(masked)) {
      final text = (m.group(2) ?? '').trim();
      final id = ((m.group(3) ?? '').trim().isEmpty ? text : (m.group(3) ?? '').trim()).toLowerCase();
      final href = defs[id];
      if (href == null || href.isEmpty) continue;
      result.add(
        ScannedLink(text: text, href: href, isImage: m.group(1) == '!', line: _lineOf(masked, m.start)),
      );
    }

    result.sort((a, b) => a.line.compareTo(b.line));
    return result;
  }

  static int _lineOf(String text, int index) {
    var line = 0;
    for (var i = 0; i < index && i < text.length; i++) {
      if (text.codeUnitAt(i) == 10) line++;
    }
    return line;
  }
}

class LinkResolver {
  LinkResolver({
    required this.owner,
    required this.repo,
    required this.index,
    required this.pathToDocId,
  });

  final String owner;
  final String repo;
  final TreeIndex index;
  final Map<String, String> pathToDocId;

  static String _decode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  /// 解析顺序（命中即停）：锚点 → 同仓库 GitHub 绝对 URL → 外部 → 相对/根路径 →
  /// 精确匹配 → 大小写不敏感 → 目录补 README → 失败记 missing。
  ResolvedLink resolve(String fromPath, String href, {String? fromDocId}) {
    final raw = href.trim();
    if (raw.isEmpty) return ResolvedLink(raw: href, kind: EdgeKind.missing);

    if (raw.startsWith('#')) {
      return ResolvedLink(
        raw: href,
        kind: EdgeKind.anchorOnly,
        docId: fromDocId ?? fromPath,
        anchor: _decode(raw.substring(1)),
      );
    }

    var pathPart = raw;
    String? anchor;
    final hashAt = pathPart.indexOf('#');
    if (hashAt >= 0) {
      anchor = _decode(pathPart.substring(hashAt + 1));
      pathPart = pathPart.substring(0, hashAt);
    }
    final queryAt = pathPart.indexOf('?');
    if (queryAt >= 0) pathPart = pathPart.substring(0, queryAt);

    var kind = EdgeKind.rel;

    final schemeAt = pathPart.indexOf('://');
    if (schemeAt > 0) {
      final uri = Uri.tryParse(raw);
      if (uri == null) return ResolvedLink(raw: href, kind: EdgeKind.external, anchor: anchor);
      final host = uri.host.toLowerCase();
      final sameRepo = (host == 'github.com' || host == 'www.github.com') &&
          uri.pathSegments.length >= 5 &&
          uri.pathSegments[0] == owner &&
          uri.pathSegments[1] == repo;
      if (!sameRepo) {
        return ResolvedLink(raw: href, kind: EdgeKind.external, anchor: anchor);
      }
      // https://github.com/o/r/blob/<ref>/a/b.md → a/b.md
      final segs = uri.pathSegments;
      final mode = segs[2];
      if (mode != 'blob' && mode != 'tree' && mode != 'raw') {
        return ResolvedLink(raw: href, kind: EdgeKind.external, anchor: anchor);
      }
      final rest = segs.skip(4).join('/');
      pathPart = mode == 'tree' ? '$rest/' : rest;
      kind = EdgeKind.abs;
      anchor ??= uri.fragment.isEmpty ? null : _decode(uri.fragment);
    } else if (pathPart.startsWith('mailto:') || pathPart.startsWith('tel:')) {
      return ResolvedLink(raw: href, kind: EdgeKind.external, anchor: anchor);
    }

    if (pathPart.isEmpty) {
      return ResolvedLink(raw: href, kind: EdgeKind.anchorOnly, docId: fromDocId ?? fromPath, anchor: anchor);
    }

    final decoded = _decode(pathPart);
    String combined;
    if (decoded.startsWith('/')) {
      combined = decoded.substring(1);
      kind = EdgeKind.abs;
    } else {
      combined = p.posix.normalize(p.posix.join(p.posix.dirname(fromPath), decoded));
    }
    if (combined == '.' || combined == './') combined = '';
    if (combined.startsWith('../')) return ResolvedLink(raw: href, kind: EdgeKind.missing, anchor: anchor);

    final endsWithSlash = combined.endsWith('/');
    final clean = endsWithSlash ? combined.substring(0, combined.length - 1) : combined;

    final blobPath = _matchBlob(clean, endsWithSlash: endsWithSlash) ??
        (endsWithSlash ? _matchBlob(clean, endsWithSlash: false) : null);
    if (blobPath != null) {
      final docId = pathToDocId[blobPath];
      return ResolvedLink(
        raw: href,
        kind: kind,
        docId: docId,
        anchor: anchor,
        path: blobPath,
        isAttachment: docId == null,
      );
    }

    final dirMatch = _matchDir(clean);
    if (dirMatch != null) {
      final readme = _readmeIn(dirMatch);
      if (readme != null) {
        return ResolvedLink(
          raw: href,
          kind: kind,
          docId: pathToDocId[readme],
          anchor: anchor,
          path: readme,
        );
      }
      // 纯文件目录：没有 README 也允许点进去看文件列表
      return ResolvedLink(raw: href, kind: kind, anchor: anchor, path: dirMatch, isFolder: true);
    }

    // 指向 "目录/README.md"、但该目录其实没有 README 的死链：
    // 按目录处理，显示目录里的文件，而不是"目标缺失"。
    final base = p.posix.basename(clean).toLowerCase();
    if (_readmeNames.contains(base)) {
      final parent = p.posix.dirname(clean);
      final dir = parent == '.' || parent == '/' ? '' : parent;
      final match = _matchDir(dir);
      if (match != null) {
        return ResolvedLink(raw: href, kind: kind, anchor: anchor, path: match, isFolder: true);
      }
    }

    return ResolvedLink(raw: href, kind: EdgeKind.missing, anchor: anchor, path: clean);
  }

  String? _matchBlob(String path, {required bool endsWithSlash}) {
    if (endsWithSlash) return null;
    final direct = index.resolveCaseInsensitive(path);
    if (direct != null && index.hasBlob(direct)) return direct;
    return null;
  }

  String? _matchDir(String path) {
    if (path.isEmpty) return '';
    final direct = index.resolveCaseInsensitive(path);
    if (direct != null && index.hasDir(direct)) return direct;
    return null;
  }

  String? _readmeIn(String dir) {
    for (final name in const ['README.md', 'readme.md', 'ReadMe.md', 'README.MD', 'readme.markdown']) {
      final candidate = dir.isEmpty ? name : '$dir/$name';
      final hit = index.resolveCaseInsensitive(candidate);
      if (hit != null && index.hasBlob(hit)) return hit;
    }
    for (final blob in index.blobsIn(dir)) {
      final name = blob.substring(blob.lastIndexOf('/') + 1).toLowerCase();
      if (name == 'readme.md' || name == 'readme.markdown' || name == 'readme') return blob;
    }
    return null;
  }
}
