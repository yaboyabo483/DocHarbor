import '../../domain/models/tree_snapshot.dart';
import 'html_inline.dart';
import 'tree_index.dart';

/// 文档节点识别的唯一规则来源：不认目录名，只认"这个目录里有没有 README"。
/// 规则（§3.2）：有 README 的目录 = 文档节点；根目录 README = 首页；
/// 根目录散落的 .md = 独立文档；其余目录 = 纯分组。
class Discovery {
  Discovery({
    required this.docs,
    required this.attachments,
    required this.pathToDocId,
    required this.orphanGroups,
  });

  final Map<String, DocNode> docs;
  final Map<String, List<Attachment>> attachments;
  final Map<String, String> pathToDocId;

  /// 没有任何 README 的目录（纯分组节点）。
  final Set<String> orphanGroups;

  int get docCount => docs.length;
}

const Set<String> _readmeNames = {'readme.md', 'readme.markdown', 'readme.txt', 'readme'};

bool _isReadme(String fileName) => _readmeNames.contains(fileName.toLowerCase());

Discovery discoverDocs(TreeIndex index) {
  final docs = <String, DocNode>{};
  final attachments = <String, List<Attachment>>{};
  final pathToDocId = <String, String>{};
  final dirsWithDoc = <String>{};

  final allDirs = <String>['', ...index.dirs];

  for (final dir in allDirs) {
    final blobs = index.blobsIn(dir);
    if (blobs.isEmpty) continue;

    String? readmePath;
    for (final p in blobs) {
      final name = p.substring(p.lastIndexOf('/') + 1);
      if (_isReadme(name)) {
        readmePath = p;
        break;
      }
    }

    if (readmePath != null) {
      final id = dir;
      final readme = index.blob(readmePath)!;
      final others = <Attachment>[];
      for (final p in blobs) {
        if (p == readmePath) continue;
        others.add(_attachment(index, p));
      }
      docs[id] = DocNode(
        id: id,
        path: readmePath,
        title: _titleFor(dir, readmePath),
        dir: dir,
        sha: readme.sha,
        bytes: readme.size,
        attachments: others,
      );
      attachments[id] = others;
      pathToDocId[readmePath] = id;
      dirsWithDoc.add(dir);
    } else if (dir.isEmpty) {
      // 根目录没有 README 时，散落的 md 仍是文档
      for (final p in blobs) {
        if (!p.toLowerCase().endsWith('.md') && !p.toLowerCase().endsWith('.markdown')) continue;
        docs[p] = DocNode(
          id: p,
          path: p,
          title: _titleFor('', p),
          dir: '',
          sha: index.blob(p)!.sha,
          bytes: index.blob(p)!.size,
        );
        pathToDocId[p] = p;
      }
    }
  }

  // 根目录即使有 README，也不吞掉其它散落文档
  if (docs.containsKey('')) {
    for (final p in index.blobsIn('')) {
      if (pathToDocId.containsKey(p)) continue;
      if (!p.toLowerCase().endsWith('.md')) continue;
      docs[p] = DocNode(
        id: p,
        path: p,
        title: _titleFor('', p),
        dir: '',
        sha: index.blob(p)!.sha,
        bytes: index.blob(p)!.size,
      );
      pathToDocId[p] = p;
    }
  }

  final orphan = <String>{};
  for (final d in index.dirs) {
    if (!dirsWithDoc.contains(d)) orphan.add(d);
  }

  return Discovery(
    docs: docs,
    attachments: attachments,
    pathToDocId: pathToDocId,
    orphanGroups: orphan,
  );
}

Attachment _attachment(TreeIndex index, String path) {
  final entry = index.blob(path)!;
  final name = path.substring(path.lastIndexOf('/') + 1);
  final kind = entry.isImage
      ? 'image'
      : (entry.isMarkdown ? 'doc' : (entry.ext == 'pdf' ? 'pdf' : 'other'));
  return Attachment(path: path, name: name, kind: kind, sha: entry.sha, bytes: entry.size);
}

String _titleFor(String dir, String readmePath) {
  if (dir.isEmpty) {
    final name = readmePath.substring(readmePath.lastIndexOf('/') + 1);
    return _isReadme(name) ? '首页' : _stripExt(name);
  }
  final seg = dir.substring(dir.lastIndexOf('/') + 1);
  return seg;
}

String _stripExt(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? name : name.substring(0, i);
}

/// 正文拿到后用首个 H1 覆盖标题（比目录名准），空则保持原样。
String? titleFromMarkdown(String markdown) {
  for (final line in markdown.split('\n').take(200)) {
    final m = RegExp(r'^\s{0,3}#\s+(.*?)\s*#*\s*$').firstMatch(line);
    if (m != null) {
      // 标题里也可能夹 <strong> 之类的标签
      final t = stripHtml(m.group(1)!).trim();
      if (t.isNotEmpty) return t.length > 80 ? t.substring(0, 80) : t;
    }
  }
  return null;
}
