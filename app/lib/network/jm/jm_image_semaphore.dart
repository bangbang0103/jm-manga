import 'dart:async';
import 'dart:math' as math;

/// 预加载任务在信号量队列中被取消时抛出的异常。
class JmImagePreloadCancelledException implements Exception {
  const JmImagePreloadCancelledException();

  @override
  String toString() => 'JmImagePreloadCancelledException';
}

class _SemaphoreWaiter {
  final Completer<void> completer;
  int priority;
  final int seq;
  bool cancellable;
  final Object? key;

  _SemaphoreWaiter({
    required this.completer,
    required this.priority,
    required this.seq,
    required this.cancellable,
    required this.key,
  });
}

/// 支持优先级调度与预加载取消的信号量，控制同时进行的图片下载数量。
///
/// 高优先级请求（如当前可见页）可插队到低优先级预加载之前；
/// 跳页或切换章节时可取消尚未开始执行的预加载等待项。
/// 也作为图片缓存 evict 的串行化锁使用（容量 1）。
class JmImageSemaphore {
  final int _max;
  int _current = 0;
  int _nextSeq = 0;
  final List<_SemaphoreWaiter> _waiters = [];

  JmImageSemaphore(this._max) : assert(_max > 0);

  Future<void> acquire({
    int priority = 0,
    bool cancellable = false,
    Object? key,
  }) async {
    if (_current < _max) {
      _current++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(
      _SemaphoreWaiter(
        completer: completer,
        priority: priority,
        seq: _nextSeq++,
        cancellable: cancellable,
        key: key,
      ),
    );
    await completer.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      var bestIndex = 0;
      for (var i = 1; i < _waiters.length; i++) {
        final candidate = _waiters[i];
        final best = _waiters[bestIndex];
        if (candidate.priority > best.priority ||
            (candidate.priority == best.priority && candidate.seq < best.seq)) {
          bestIndex = i;
        }
      }
      final next = _waiters.removeAt(bestIndex);
      next.completer.complete();
    } else if (_current > 0) {
      _current--;
    }
  }

  /// 提升等待队列中指定 key 的优先级，并可关闭其可取消标记。
  void promote(Object key, {required int priority, bool? cancellable}) {
    for (final waiter in _waiters) {
      if (waiter.key == key) {
        waiter.priority = math.max(waiter.priority, priority);
        if (cancellable != null) {
          waiter.cancellable = waiter.cancellable && cancellable;
        }
      }
    }
  }

  /// 取消所有仍在队列中等待的预加载请求，返回被取消的数量。
  int cancelPendingPreloads({void Function(Object key)? onCancel}) {
    var cancelled = 0;
    for (var i = _waiters.length - 1; i >= 0; i--) {
      final waiter = _waiters[i];
      if (waiter.cancellable) {
        _waiters.removeAt(i);
        if (waiter.key != null) {
          onCancel?.call(waiter.key!);
        }
        waiter.completer.completeError(const JmImagePreloadCancelledException());
        cancelled++;
      }
    }
    return cancelled;
  }
}
