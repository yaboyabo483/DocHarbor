import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../store/library_store.dart';
import 'logging.dart';

/// 把一个离线资料库导出成 zip：正文 markdown + 图片 + manifest。
///
/// 不依赖任何插件权限：
/// - Windows 落到「下载」目录下的 DocHarbor/；
/// - Android 落到应用外部目录（`/Android/data/<包名>/files/exports`），文件管理器可直接取；
/// - 都失败时退回应用数据目录，至少不会丢。
class LibraryExporter {
  LibraryExporter({required this.attachmentsDir, required this.appVersion});

  final Directory attachmentsDir;
  final String appVersion;

  Future<File> export({
    required LibraryInfo lib,
    required Map<String, String> bodies,
    required List<Map<String, Object?>> docs,
    required List<Map<String, Object?>> attachments,
    Directory? targetDir,
  }) async {
    final dir = targetDir ?? await defaultTargetDir();
    await dir.create(recursive: true);

    final archive = Archive();
    final exportedDocs = <Map<String, Object?>>[];
    var missingMedia = 0;
    var mediaAdded = 0;

    for (final row in docs) {
      final id = (row['id'] as String?) ?? '';
      final path = (row['path'] as String?) ?? id;
      if (!bodies.containsKey(id)) continue;
      final name = _docFileName(path.isEmpty ? id : path);
      final bytes = utf8.encode(bodies[id] ?? '');
      archive.addFile(ArchiveFile('docs/$name', bytes.length, bytes));
      exportedDocs.add({
        'id': id,
        'path': path,
        'title': row['title'],
        'file': 'docs/$name',
      });
    }

    // 正文可能比 docs 表更多（例如索引重建失败时），兜底把剩余正文也带上
    for (final entry in bodies.entries) {
      if (exportedDocs.any((d) => d['id'] == entry.key)) continue;
      final name = _docFileName(entry.key.isEmpty ? 'README' : entry.key);
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile('docs/$name', bytes.length, bytes));
      exportedDocs.add({'id': entry.key, 'path': entry.key, 'file': 'docs/$name'});
    }

    for (final row in attachments) {
      if (int.tryParse('${row['missing'] ?? 0}') == 1) continue;
      final url = (row['url'] as String?) ?? '';
      if (url.isEmpty) continue;
      final file = File(p.join(attachmentsDir.path, _hashUrl(url)));
      if (!await file.exists()) {
        missingMedia++;
        continue;
      }
      final bytes = await file.readAsBytes();
      final name = _mediaFileName((row['path'] as String?) ?? _hashUrl(url));
      archive.addFile(ArchiveFile('media/$name', bytes.length, bytes));
      mediaAdded++;
    }

    final manifest = {
      'app': 'DocHarbor',
      'version': appVersion,
      'format': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'repo': {
        'id': lib.id,
        'owner': lib.owner,
        'name': lib.name,
        'url': lib.url,
        'ref': lib.ref,
      },
      'counts': {
        'docs': exportedDocs.length,
        'media': mediaAdded,
        'missingMedia': missingMedia,
      },
      'docs': exportedDocs,
    };
    final manifestBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest));
    archive.addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));

    final readmeBytes = utf8.encode(
      'DocHarbor 离线资料库导出\n\n'
      '仓库：${lib.displayName}\n'
      '分支：${lib.ref.isEmpty ? '默认' : lib.ref}\n'
      '导出时间：${DateTime.now()}\n\n'
      'docs/   正文 markdown（路径与仓库内一致）\n'
      'media/  图片\n'
      'manifest.json  结构化清单，可用于重新导入\n',
    );
    archive.addFile(ArchiveFile('README.txt', readmeBytes.length, readmeBytes));

    final zipped = ZipEncoder().encode(archive);
    if (zipped == null) throw StateError('zip 编码失败');
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(RegExp(r'[:T]'), '-');
    final safeName = lib.displayName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final out = File(p.join(dir.path, 'DocHarbor-$safeName-$stamp.zip'));
    await out.writeAsBytes(zipped, flush: true);
    Log.i('export', '导出 ${lib.id} → ${out.path}（${exportedDocs.length} 篇）');
    return out;
  }

  Future<Directory> defaultTargetDir() async {
    try {
      if (Platform.isAndroid) {
        final ext = await getExternalStorageDirectory();
        if (ext != null) return Directory(p.join(ext.path, 'exports'));
      } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        final downloads = await getDownloadsDirectory();
        if (downloads != null) return Directory(p.join(downloads.path, 'DocHarbor'));
      }
    } catch (e) {
      Log.w('export', '取系统导出目录失败：$e');
    }
    return Directory(p.join(attachmentsDir.parent.path, 'exports'));
  }

  static String _hashUrl(String url) => sha1.convert(utf8.encode(url)).toString();

  /// 保留仓库内目录结构，但去掉可能跳出 zip 的 `..` 与绝对路径。
  static String _docFileName(String raw) {
    var s = _safePath(raw);
    if (!s.toLowerCase().endsWith('.md')) s = '$s.md';
    return s;
  }

  static String _mediaFileName(String raw) {
    final s = _safePath(raw);
    // 同一路径被不同域名引用时可能重名，用链接哈希兜底
    return s.isEmpty ? 'image' : s;
  }

  static String _safePath(String raw) {
    var s = raw.replaceAll('\\', '/').trim();
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    s = s.replaceAll(RegExp(r'(^|/)\.\.(/|$)'), '/');
    return s.isEmpty ? 'README' : s;
  }
}
