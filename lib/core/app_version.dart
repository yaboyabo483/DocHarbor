/// 应用版本号集中在这里：设置页显示、更新检查与发布脚本共用同一处。
class AppVersion {
  AppVersion._();

  static const String current = '1.0.12';

  /// 兼容旧设置页的展示字段。
  static const String display = current;

  /// 语义化版本比较：忽略 v 前缀、预发布后缀与构建号，只比数字段。
  static int compare(String a, String b) {
    int parse(String s) => int.tryParse(s) ?? 0;
    String core(String s) {
      var v = s.trim();
      if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
      final cut = v.indexOf(RegExp(r'[-+]'));
      return cut < 0 ? v : v.substring(0, cut);
    }

    final pa = core(a).split('.').map(parse).toList();
    final pb = core(b).split('.').map(parse).toList();
    final n = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < n; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }
}
