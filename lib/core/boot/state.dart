/// 启动阶段：UI 只按这个枚举决定"骨架/正文/灰条/错误页"，不再散落 bool。
enum BootPhase {
  idle,
  cacheSkeleton,
  networkLoading,
  ready,
  degraded,
  failed;

  bool get hasContent => this == BootPhase.ready || this == BootPhase.degraded;
  bool get isLoading => this == BootPhase.cacheSkeleton || this == BootPhase.networkLoading || this == BootPhase.idle;
}
