/// 候选池的三个来源。来源只负责"给候选"，不负责评分与排序。
class IpSeed {
  const IpSeed({required this.ip, this.monitors = const [], this.chinazMs});

  final String ip;
  final List<String> monitors;

  /// 站长工具原始响应时间，只作参考展示。
  final int? chinazMs;

  IpSeed merge(IpSeed other) => IpSeed(
        ip: ip,
        monitors: {...monitors, ...other.monitors}.toList(),
        chinazMs: chinazMs == null
            ? other.chinazMs
            : (other.chinazMs == null ? chinazMs : (chinazMs! < other.chinazMs! ? chinazMs : other.chinazMs)),
      );
}

abstract class IpSource {
  String get name;
  Future<List<IpSeed>> fetch();
}

/// 合法公网 IPv4：排除私网/回环/保留段，避免把 CDN 内网地址拿去测。
bool isPublicIpv4(String ip) {
  final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(ip);
  if (m == null) return false;
  final p = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
  if (p.any((v) => v > 255)) return false;
  final a = p[0];
  final b = p[1];
  if (a == 0 || a == 10 || a == 127) return false;
  if (a == 169 && b == 254) return false;
  if (a == 172 && b >= 16 && b <= 31) return false;
  if (a == 192 && b == 168) return false;
  if (a == 100 && b >= 64 && b <= 127) return false;
  if (a >= 224) return false;
  return true;
}
