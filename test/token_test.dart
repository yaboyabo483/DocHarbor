import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/net/token_probe.dart';

void main() {
  group('token 打码', () {
    test('保留前缀与后四位', () {
      final masked = maskToken('ghp_abcdefghijklmnopqrst');
      expect(masked.startsWith('ghp_ab'), isTrue);
      expect(masked.endsWith('qrst'), isTrue);
      expect(masked.contains('cdefgh'), isFalse);
    });

    test('空 token 显示未配置', () {
      expect(maskToken('   '), '未配置');
    });

    test('短 token 只露前两位', () {
      expect(maskToken('short'), 'sh…');
    });
  });

  group('前缀粗校验', () {
    test('细粒度与经典都能识别', () {
      expect(looksLikeGitHubToken('github_pat_11ABCDEF'), isTrue);
      expect(looksLikeGitHubToken('ghp_1234567890'), isTrue);
    });

    test('明显的错误输入被拒', () {
      expect(looksLikeGitHubToken('my-password'), isFalse);
      expect(looksLikeGitHubToken(''), isFalse);
    });
  });

  group('配额解析', () {
    test('标准 /rate_limit 结构', () {
      final info = RateLimitInfo.parse({
        'resources': {
          'core': {'limit': 5000, 'remaining': 4987, 'reset': 1796400000},
        },
      });
      expect(info.limit, 5000);
      expect(info.remaining, 4987);
      expect(info.anonymous, isFalse);
      expect(info.exhausted, isFalse);
      expect(info.resetAt, isNotNull);
    });

    test('匿名档被识别出来', () {
      final info = RateLimitInfo.parse({
        'rate': {'limit': 60, 'remaining': 0},
      });
      expect(info.anonymous, isTrue);
      expect(info.exhausted, isTrue);
      expect(info.usedRatio, 1);
    });

    test('缺字段不崩', () {
      final info = RateLimitInfo.parse({});
      expect(info.limit, 0);
      expect(info.remaining, 0);
    });
  });
}
