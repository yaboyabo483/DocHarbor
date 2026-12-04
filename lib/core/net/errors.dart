/// 网络层错误分类：调用方只需要判断"能不能重试"和"是不是没资源"。
class GhException implements Exception {
  GhException(this.message, {this.statusCode, this.retryable = false});

  final String message;
  final int? statusCode;
  final bool retryable;

  @override
  String toString() => 'GhException($statusCode): $message';
}

class GhNotFound extends GhException {
  GhNotFound([super.message = '仓库或文件不存在']) : super(statusCode: 404);
}

class GhRateLimited extends GhException {
  GhRateLimited({this.resetAt})
      : super('GitHub 限流：匿名只有 60 次/小时。可在设置里填 Token（5000 次/小时）或稍后重试', statusCode: 403);

  final DateTime? resetAt;

  bool get canRetryNow {
    final t = resetAt;
    return t != null && DateTime.now().isAfter(t);
  }
}

class GhUnreachable extends GhException {
  GhUnreachable(super.message) : super(retryable: true);
}

class GhParseError extends GhException {
  GhParseError(super.message);
}
