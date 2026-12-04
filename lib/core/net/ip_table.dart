import 'dart:convert';

/// 域名 → IP 覆盖表。只影响"TCP 连哪儿"，不影响 Host/SNI/证书。
class IpTable {
  const IpTable({this.revision = '', this.hostToIp = const {}});

  final String revision;
  final Map<String, String> hostToIp;

  static const IpTable empty = IpTable();

  bool get isEmpty => hostToIp.isEmpty;

  /// GitHub 相关域名的完整集合；测速/覆盖都围绕这几个域。
  static const List<String> trackedHosts = [
    'github.com',
    'api.github.com',
    'raw.githubusercontent.com',
    'codeload.github.com',
    'github.githubassets.com',
    'objects.githubusercontent.com',
  ];

  String? ipFor(String host) {
    final h = host.toLowerCase();
    final direct = hostToIp[h];
    if (direct != null) return direct;
    for (final entry in hostToIp.entries) {
      if (h.endsWith('.${entry.key}')) return entry.value;
    }
    return null;
  }

  IpTable withIp(String ip, {List<String> hosts = trackedHosts}) => IpTable(
        revision: DateTime.now().microsecondsSinceEpoch.toString(),
        hostToIp: {for (final h in hosts) h: ip},
      );

  IpTable cleared() => IpTable(revision: DateTime.now().microsecondsSinceEpoch.toString());

  Map<String, dynamic> toJson() => {'revision': revision, 'hosts': hostToIp};

  factory IpTable.fromJson(Map<String, dynamic> j) {
    final hosts = <String, String>{};
    final raw = j['hosts'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (k is String && v is String) hosts[k.toLowerCase()] = v;
      });
    }
    return IpTable(revision: j['revision'] as String? ?? '', hostToIp: hosts);
  }

  String encode() => jsonEncode(toJson());

  static IpTable decode(String? raw) {
    if (raw == null || raw.isEmpty) return IpTable.empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return IpTable.empty;
      return IpTable.fromJson(decoded.cast<String, dynamic>());
    } catch (_) {
      return IpTable.empty;
    }
  }

  @override
  String toString() => isEmpty ? '直连' : '${hostToIp['github.com'] ?? '-'} (${trackedHosts.first})';
}
