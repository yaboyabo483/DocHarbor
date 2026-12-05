/// 文件能力判定：只有明确认识的文本类型才按文本打开，其余一律走"下载查看"，
/// 避免把二进制当 UTF-8 渲染成乱码。
enum FileKind { markdown, image, text, binary }

class FileKinds {
  FileKinds._();

  static const int maxTextBytes = 4 * 1024 * 1024;
  static const int maxImageBytes = 12 * 1024 * 1024;

  static const Set<String> _imageExts = {
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'ico',
  };

  static const Set<String> _textExts = {
    'txt', 'md', 'markdown', 'json', 'jsonc', 'json5', 'yaml', 'yml', 'xml',
    'html', 'htm', 'xhtml', 'css', 'scss', 'sass', 'less', 'svg',
    'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'dart', 'java', 'kt', 'kts',
    'py', 'rb', 'go', 'rs', 'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'hh',
    'cs', 'php', 'pl', 'lua', 'r', 'swift', 'm', 'mm', 'scala', 'clj',
    'sh', 'bash', 'zsh', 'fish', 'ps1', 'bat', 'cmd',
    'sql', 'graphql', 'gql', 'proto', 'toml', 'ini', 'cfg', 'conf', 'properties',
    'gradle', 'pro', 'mk', 'make', 'cmake', 'dockerfile', 'gitignore',
    'gitattributes', 'editorconfig', 'env', 'csv', 'tsv', 'log', 'vue',
    'svelte', 'astro', 'tex', 'rst', 'adoc', 'org', 'diff', 'patch',
    'lock', 'sum', 'mod', 'work', 'plist', 'pbxproj', 'xcconfig',
    'entitlements', 'csproj', 'sln', 'vcxproj', 'props', 'targets',
  };

  static const Set<String> _textNames = {
    'readme', 'license', 'licence', 'notice', 'authors', 'contributors',
    'changelog', 'changes', 'makefile', 'dockerfile', 'procfile', 'gemfile',
    'rakefile', 'vagrantfile', 'jenkinsfile', 'codeowners',
    'gradlew', 'mvnw', 'configure',
  };

  static String nameOf(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  static String extOf(String path) {
    final n = nameOf(path);
    final i = n.lastIndexOf('.');
    return i <= 0 ? '' : n.substring(i + 1).toLowerCase();
  }

  static bool isImage(String path) => _imageExts.contains(extOf(path));

  static FileKind of(String path, {int size = 0}) {
    final ext = extOf(path);
    if (ext == 'md' || ext == 'markdown') {
      return size > maxTextBytes ? FileKind.binary : FileKind.markdown;
    }
    if (isImage(path)) {
      // 几十 MB 的 BMP/TIFF 读进内存会直接卡死，按二进制处理，走下载。
      return size > maxImageBytes ? FileKind.binary : FileKind.image;
    }
    if (_textExts.contains(ext)) {
      return size > maxTextBytes ? FileKind.binary : FileKind.text;
    }
    final name = nameOf(path).toLowerCase();
    if (ext.isEmpty && (_textNames.contains(name) || name.startsWith('.'))) {
      return size > maxTextBytes ? FileKind.binary : FileKind.text;
    }
    return FileKind.binary;
  }

  static bool isTextLike(String path) {
    final k = of(path);
    return k == FileKind.text || k == FileKind.markdown;
  }

  static String label(FileKind kind) => switch (kind) {
        FileKind.markdown => 'Markdown',
        FileKind.image => '图片',
        FileKind.text => '文本',
        FileKind.binary => '文件',
      };
}
