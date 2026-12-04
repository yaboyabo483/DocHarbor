import 'dart:async';
import 'dart:collection';

/// 预取队列：限长 20、LRU 淘汰、同 key 在途去重。
/// 结果写同一套缓存表，所以"预取"就等于"缓存命中"，不存在第二条读取路径。
class PrefetchQueue {
  PrefetchQueue({this.max = 20, this.concurrency = 4});

  int max;
  int concurrency;

  final LinkedHashMap<String, _Task> _pending = LinkedHashMap<String, _Task>();
  final Set<String> _inflight = {};

  int _active = 0;
  bool _paused = false;
  int get pendingCount => _pending.length;
  int get inflightCount => _inflight.length;

  void configure({int? max, int? concurrency, bool? paused}) {
    if (concurrency != null) this.concurrency = concurrency.clamp(1, 8);
    if (paused != null) _paused = paused;
    if (max != null && _pending.length > max) {
      final drop = _pending.keys.take(_pending.length - max).toList();
      for (final k in drop) {
        _pending.remove(k);
      }
    }
  }

  /// priority 越小越先跑：0 当前文档图片 / 1 下一章正文 / 2 邻接 ±2 / 3 其它
  void enqueue(String key, Future<void> Function() job, {int priority = 2}) {
    if (_pending.containsKey(key) || _inflight.contains(key)) {
      // 已在队列里的低优先级任务被高优先级请求时上浮
      final existing = _pending[key];
      if (existing != null && priority < existing.priority) {
        _pending.remove(key);
        _pending[key] = _Task(job, priority);
      }
      return;
    }
    _pending[key] = _Task(job, priority);
    if (_pending.length > max) {
      final victim = _lowestPriorityKey();
      if (victim != null) _pending.remove(victim);
    }
    _pump();
  }

  String? _lowestPriorityKey() {
    if (_pending.isEmpty) return null;
    String? key;
    var worst = -1;
    for (final entry in _pending.entries) {
      if (entry.value.priority >= worst) {
        worst = entry.value.priority;
        key = entry.key;
      }
    }
    return key;
  }

  void _pump() {
    if (_paused) return;
    while (_active < concurrency && _pending.isNotEmpty) {
      final key = _nextKey();
      if (key == null) return;
      final task = _pending.remove(key)!;
      _inflight.add(key);
      _active++;
      unawaited(
        task.job().catchError((Object _) {}).whenComplete(() {
          _active--;
          _inflight.remove(key);
          _pump();
        }),
      );
    }
  }

  String? _nextKey() {
    String? best;
    var bestPriority = 1 << 30;
    for (final entry in _pending.entries) {
      if (entry.value.priority < bestPriority) {
        bestPriority = entry.value.priority;
        best = entry.key;
      }
    }
    return best;
  }

  /// 路由切换时丢弃低优先级任务，避免用户已经走远还在偷偷下载。
  void dropWhere(bool Function(String key) test) {
    _pending.removeWhere((key, _) => test(key));
  }

  void clear() {
    _pending.clear();
  }
}

class _Task {
  _Task(this.job, this.priority);

  final Future<void> Function() job;
  final int priority;
}
