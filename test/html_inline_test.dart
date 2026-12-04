import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/parse/html_inline.dart';

void main() {
  group('内联 HTML 降级', () {
    test('strong / b 变加粗', () {
      expect(htmlToMarkdown('<strong>重点</strong>'), '**重点**');
      expect(htmlToMarkdown('前<b>中</b>后'), '前**中**后');
      expect(htmlToMarkdown('<STRONG class="x">大写</STRONG>'), '**大写**');
    });

    test('与已有 Markdown 混排不串味', () {
      const src = '正文**已加粗**，<strong>HTML 加粗</strong>，还有 `代码`。';
      expect(htmlToMarkdown(src), '正文**已加粗**，**HTML 加粗**，还有 `代码`。');
    });

    test('em / i / del / code', () {
      expect(htmlToMarkdown('<em>斜体</em>'), '*斜体*');
      expect(htmlToMarkdown('<i>斜</i>'), '*斜*');
      expect(htmlToMarkdown('<s>删</s>'), '~~删~~');
      expect(htmlToMarkdown('<code>a+b</code>'), '`a+b`');
    });

    test('img 带属性也能转成 Markdown 图片', () {
      expect(
        htmlToMarkdown('<img src="图片/a.jpeg" height="520">'),
        '![](图片/a.jpeg)',
      );
      expect(
        htmlToMarkdown('<img src="x.png" alt="示意" width="640"/>'),
        '![示意](x.png)',
      );
    });

    test('a 标签变链接、br 变换行、其余标签去掉', () {
      expect(htmlToMarkdown('<a href="https://e.com">看这里</a>'), '[看这里](https://e.com)');
      expect(htmlToMarkdown('上一行<br>下一行'), '上一行\n下一行');
      expect(htmlToMarkdown('<div align="center"><p>正文</p></div>'), '正文');
    });

    test('嵌套 strong+em 也处理', () {
      expect(htmlToMarkdown('<strong>粗<em>斜</em></strong>'), '**粗*斜***');
    });

    test('围栏代码里的 HTML 保持原样', () {
      const src = '```html\n<strong>不该变</strong>\n<img src="x.png">\n```';
      expect(htmlToMarkdown(src), src);
    });

    test('没有尖括号时原样返回（不做无谓重写）', () {
      const src = '# 标题\n\n普通 **markdown** 正文。';
      expect(htmlToMarkdown(src), same(src));
    });
  });

  group('stripHtml', () {
    test('标题去标签保留文字', () {
      expect(stripHtml('<strong>三天秘法</strong>入门'), '三天秘法入门');
      expect(stripHtml('纯文本'), '纯文本');
    });
  });
}
