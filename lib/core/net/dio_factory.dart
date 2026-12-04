import 'dart:async';

import 'package:dio/dio.dart';

import '../io/logging.dart';
import 'errors.dart';
import 'ip_override_adapter.dart';

class NetFactory {
  NetFactory._();

  static const String userAgent = 'DocHarbor/1.0 (portable github reader)';

  /// GitHub API 专用：带 API 版本头、限流识别、幂等重试。
  /// 所有 Dio 共用同一个 Adapter 实例，切换节点时一次 swap 全面生效。
  /// token 可选：未登录只有 60 次/小时，填 PAT 后 5000 次/小时。
  static Dio github({required IpOverrideAdapter adapter, String Function()? token}) {
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://api.github.com',
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 25),
        sendTimeout: const Duration(seconds: 15),
        headers: {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'User-Agent': userAgent,
        },
        validateStatus: (code) => code != null && code >= 200 && code < 400,
        responseType: ResponseType.json,
      ),
    );
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(_AuthInterceptor(token));
    dio.interceptors.add(_ErrorMappingInterceptor());
    dio.interceptors.add(_RetryInterceptor(dio));
    return dio;
  }

  /// 裸 HTTP（chinaz / 镜像 / 自定义订阅）：不带 GitHub 头，但仍走同一 Adapter。
  static Dio plain({IpOverrideAdapter? adapter, String baseUrl = 'https://github.com'}) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        headers: {'User-Agent': userAgent},
        responseType: ResponseType.plain,
        validateStatus: (code) => code != null && code >= 200 && code < 400,
      ),
    );
    if (adapter != null) {
      dio.httpClientAdapter = adapter;
    }
    return dio;
  }
}

/// 可选 PAT：每次请求现取，改设置后不需要重建 Dio。
class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this._token);

  final String Function()? _token;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final t = _token?.call().trim() ?? '';
    // 显式传入的 Authorization（例如"保存前先验证"）优先
    if (t.isNotEmpty && options.headers['Authorization'] == null) {
      options.headers['Authorization'] = 'Bearer $t';
    }
    handler.next(options);
  }
}

/// 403 + 限流头 → 明确异常，别让上层把"限流"当"没网"处理。
class _ErrorMappingInterceptor extends Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final status = err.response?.statusCode;
    final remaining = err.response?.headers.value('x-ratelimit-remaining');
    final reset = int.tryParse(err.response?.headers.value('x-ratelimit-reset') ?? '');
    if (status == 403 && remaining == '0') {
      handler.reject(
        DioException(
          requestOptions: err.requestOptions,
          error: GhRateLimited(
            resetAt: reset == null ? null : DateTime.fromMillisecondsSinceEpoch(reset * 1000),
          ),
          response: err.response,
          type: err.type,
        ),
      );
      return;
    }
    if (status == 404) {
      handler.reject(
        DioException(
          requestOptions: err.requestOptions,
          error: GhNotFound(),
          response: err.response,
        ),
      );
      return;
    }
    handler.next(err);
  }
}

/// 只对幂等 GET 重试（300/900/2100ms），4xx 一律不重试。
class _RetryInterceptor extends Interceptor {
  _RetryInterceptor(this._dio);

  final Dio _dio;
  static const int maxAttempts = 3;

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final method = err.requestOptions.method.toUpperCase();
    // 健康探测这类请求必须一次就死，不能占着退避重试拖慢启动
    if (err.requestOptions.extra['no_retry'] == true) {
      handler.next(err);
      return;
    }
    final status = err.response?.statusCode;
    final retriableType = err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.connectionError ||
        err.type == DioExceptionType.sendTimeout;
    final retriableStatus = status != null && status >= 500;
    if (method != 'GET' || !(retriableType || retriableStatus)) {
      handler.next(err);
      return;
    }

    final attempt = (err.requestOptions.extra['retry_attempt'] as int?) ?? 0;
    if (attempt >= maxAttempts) {
      handler.next(err);
      return;
    }

    final delay = Duration(milliseconds: 300 * (1 << attempt));
    Log.w('net', '重试 ${err.requestOptions.uri} #${attempt + 1} / ${delay.inMilliseconds}ms');
    await Future<void>.delayed(delay);

    final options = err.requestOptions..extra['retry_attempt'] = attempt + 1;
    try {
      final response = await _dio.fetch<dynamic>(options);
      handler.resolve(response);
    } catch (_) {
      handler.next(err);
    }
  }
}
