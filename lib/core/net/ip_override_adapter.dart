import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../io/logging.dart';
import 'ip_table.dart';

/// 应用内域名覆盖（§四）：零系统权限、Win/Android 同一套代码。
///
/// 关键点：TCP 连到选定 IP，但 TLS 必须自己用**原域名**握手（SNI + 证书校验都按原域名）。
/// 实测在部分网络环境下，若 connectionFactory 只返回裸 Socket、由 dart:io 事后套 TLS，
/// 会得到 `Connection closed before full header was received`；返回已握手的 SecureSocket
/// 则完全正常，且证书校验强度不变（失败了就是握手异常）。
class IpOverrideAdapter implements HttpClientAdapter {
  IpOverrideAdapter({
    IpTable Function()? table,
    this.connectTimeout = const Duration(seconds: 15),
  }) : _table = table ?? (() => IpTable.empty) {
    _inner = _createInner();
  }

  IpTable Function() _table;
  final Duration connectTimeout;
  late final IOHttpClientAdapter _inner;
  int _tlsHandshakes = 0;

  /// 熔断：某个域名连续失败到阈值就临时回到直连，避免用户被一个坏节点卡死。
  static const int _failThreshold = 3;
  static const Duration _bypassWindow = Duration(minutes: 5);
  final Map<String, int> _failures = {};
  final Map<String, DateTime> _bypassUntil = {};

  /// 便于诊断页显示"覆盖是否真的生效"。
  int get tlsHandshakes => _tlsHandshakes;

  bool bypassed(String host) {
    final until = _bypassUntil[host];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _bypassUntil.remove(host);
      _failures.remove(host);
      return false;
    }
    return true;
  }

  void _noteFailure(String host) {
    final n = (_failures[host] ?? 0) + 1;
    _failures[host] = n;
    if (n >= _failThreshold && !_bypassUntil.containsKey(host)) {
      _bypassUntil[host] = DateTime.now().add(_bypassWindow);
      Log.w('net', '$host 连续失败 $n 次，临时回到直连（5 分钟）');
    }
  }

  /// 热切换：换表不重建 Dio，在途请求继续用旧表完成。
  void swap(IpTable next) {
    _table = () => next;
    _failures.clear();
    _bypassUntil.clear();
    Log.i('net', next.isEmpty ? '域名覆盖 → 直连' : '域名覆盖 → ${next.hostToIp}');
  }

  IpTable get table => _table();

  IOHttpClientAdapter _createInner() => IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient()
            ..autoUncompress = true
            ..idleTimeout = const Duration(seconds: 12)
            ..connectionTimeout = connectTimeout;
          client.connectionFactory = _connect;
          return client;
        },
      );

  Future<ConnectionTask<Socket>> _connect(Uri url, String? proxyHost, int? proxyPort) async {
    final isSecure = url.scheme == 'https';
    final port = url.port == 0 ? (isSecure ? 443 : 80) : url.port;

    // 有系统代理就交回系统逻辑，避免破坏用户既有代理配置。
    if (proxyHost != null && proxyHost.isNotEmpty) {
      return Socket.startConnect(proxyHost, proxyPort ?? 1080);
    }

    final ip = bypassed(url.host.toLowerCase()) ? null : _table().ipFor(url.host.toLowerCase());
    final target = ip ?? url.host;

    if (!isSecure) return Socket.startConnect(target, port);

    // 自己完成 TCP + TLS：TCP 打 IP，TLS 用原域名（SNI/Host/证书三者一致）。
    final raw = await Socket.connect(target, port, timeout: connectTimeout);
    try {
      final secure = await SecureSocket.secure(raw, host: url.host);
      _tlsHandshakes++;
      if (ip != null) {
        Log.d('net', 'TCP ${url.host} → $ip:$port（SNI=${url.host}）');
      }
      return ConnectionTask.fromSocket(Future<Socket>.value(secure), () {});
    } catch (e) {
      raw.destroy();
      rethrow;
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    try {
      return await _inner.fetch(options, requestStream, cancelFuture);
    } catch (e) {
      final host = options.uri.host.toLowerCase();
      if (_table().ipFor(host) != null) _noteFailure(host);
      rethrow;
    }
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}
