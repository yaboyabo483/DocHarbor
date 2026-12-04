import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/parse/anchor.dart';

void main() {
  group('GitHub 锚点', () {
    test('小写 + 空格转连字符', () {
      expect(AnchorRegistry.slugify('Hello World'), 'hello-world');
    });

    test('中文保留，标点去掉', () {
      expect(AnchorRegistry.slugify('三天秘法：入门（上）'), '三天秘法入门上');
    });

    test('行内 markdown 先还原成纯文本', () {
      expect(AnchorRegistry.slugify('**重点** `code` [链接](x.md)'), '重点-code-链接');
    });

    test('重名追加 -1/-2', () {
      final reg = AnchorRegistry();
      expect(reg.add('用法'), '用法');
      expect(reg.add('用法'), '用法-1');
      expect(reg.add('用法'), '用法-2');
    });

    test('围栏代码里的 # 不算标题', () {
      const md = '# 真标题\n```\n# 假标题\n```\n## 二级';
      final headings = extractHeadings(md);
      expect(headings.map((h) => h.text), ['真标题', '二级']);
      expect(headings.first.level, 1);
    });

    test('斜杠与多余连字符合并', () {
      expect(AnchorRegistry.slugify('A / B  C'), 'a-b-c');
    });
  });
}
