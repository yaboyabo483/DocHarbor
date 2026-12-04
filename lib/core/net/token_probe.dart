import 'package:dio/dio.dart';

/// GitHub 配额信息。/rate_limit 本身不计入配额，所以可以随便查。
class RateLimitInfo {
  const RateLimitInfo({
    required this.limit,
    required this.remaining,
    this.resetAt,
    this.anonymous = true,
    this.reason,
  });

  final int limit;
  final int remaining;
  final DateTime? resetAt;

  /// 未带 token = 匿名（60/h），带了 = 已认证（通常 5000/h）。
  final bool anonymous;

  /// 非空表示这次查询本身失败（网络/401）。
  final String? reason;

  bool get ok => reason == null;

  double get usedRatio => limit <= 0 ? 0 : ((limit - remaining) / limit).clamp(0, 1);

  /// 是否已经耗尽，界面上要给红色提示。
  bool get exhausted => remaining <= 0;

  static RateLimitInfo parse(Map<String, dynamic> json) {
    final resources = json['resources'];
    final core = resources is Map ? resources['core'] : json['rate'];
    final map = core is Map ? core : json;
    final limit = (map['limit'] as num?)?.toInt() ?? 0;
    final remaining = (map['remaining'] as num?)?.toInt() ?? 0;
    final reset = (map['reset'] as num?)?.toInt();
    return RateLimitInfo(
      limit: limit,
      remaining: remaining,
      resetAt: reset == null ? null : DateTime.fromMillisecondsSinceEpoch(reset * 1000),
      anonymous: limit <= 60,
    );
  }

  static RateLimitInfo failure(String reason) =>
      RateLimitInfo(limit: 0, remaining: 0, reason: reason);
}

/// 查配额 / 验证 token 是否可用。
class TokenProbe {
  TokenProbe(this._dio);

  final Dio _dio;

  /// [token] 为空表示"按当前身份查"（匿名或已保存的 token）。
  Future<RateLimitInfo> check({String? token}) async {
    final headers = <String, dynamic>{};
    if (token != null && token.trim().isNotEmpty) {
      // 显式头优先于拦截器里的已保存 token，方便"填之前先试"
      headers['Authorization'] = 'Bearer ${token.trim()}';
    }
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '/rate_limit',
        options: Options(
          headers: headers,
          extra: const {'no_retry': true},
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
        ),
      );
      final data = resp.data;
      if (data == null) return RateLimitInfo.failure('响应为空');
      final info = RateLimitInfo.parse(data);
      // 带了 token 但服务器仍按 60 计，说明 token 没被接受
      if (token != null && token.trim().isNotEmpty && info.limit <= 60) {
        return RateLimitInfo.failure('Token 未被接受（额度仍是匿名档）');
      }
      return info;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        final body = '${e.response?.data ?? ''}';
        if (body.contains('Bad credentials')) return RateLimitInfo.failure('Token 无效或已被撤销');
        if (code == 403) return RateLimitInfo.failure('Token 权限不足（需要能读公开仓库）');
        return RateLimitInfo.failure('Token 无效（401）');
      }
      return RateLimitInfo.failure('网络不可用：${e.type.name}');
    } catch (e) {
      return RateLimitInfo.failure('$e');
    }
  }
}

/// 日志/界面里展示 token 一律打码。
String maskToken(String token) {
  final t = token.trim();
  if (t.isEmpty) return '未配置';
  if (t.length <= 10) return '${t.substring(0, 2)}…';
  return '${t.substring(0, 6)}…${t.substring(t.length - 4)}';
}

/// 粗校验：GitHub 目前有两种前缀。
bool looksLikeGitHubToken(String token) {
  final t = token.trim();
  return t.startsWith('ghp_') ||
      t.startsWith('github_pat_') ||
      t.startsWith('gho_') ||
      t.startsWith('ghu_') ||
      t.startsWith('ghs_');
}
