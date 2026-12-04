import 'package:flutter_test/flutter_test.dart';

import 'package:docharbor/core/speed/service.dart';

/// 回归：GitHub Pages 的 IP 持有 `*.github.com` 通配证书，握手能过，
/// 但它只服务静态页面，拿来当 api.github.com 会一路 404。
/// 所以 verifyHost 必须做真实内容探测，不能只看 TLS。
void main() {
  test('Pages IP 不能冒充 api.github.com', () async {
    final ok = await SpeedService.verifyHost(
      '185.199.109.133',
      'api.github.com',
      timeout: const Duration(seconds: 8),
    );
    expect(ok, isFalse, reason: '静态页 IP 不应被当成 API 节点');
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('真实 API 主机能通过同样的探测', () async {
    final ok = await SpeedService.verifyHost(
      'api.github.com',
      'api.github.com',
      timeout: const Duration(seconds: 8),
    );
    expect(ok, isTrue);
  }, timeout: const Timeout(Duration(seconds: 40)));
}
