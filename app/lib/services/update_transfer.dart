import 'dart:async';

class UpdateCancelled implements Exception {
  @override
  String toString() => 'Update cancelled';
}

class UpdateCancellation {
  bool _cancelled = false;
  final _listeners = <void Function()>{};
  bool get cancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) { listener(); }
  }
  void _add(void Function() listener) { _listeners.add(listener); }
  void _remove(void Function() listener) { _listeners.remove(listener); }
}

/// Covers headers and every body read, including a slow trickle that never
/// hits the idle deadline. Cancellation listeners are removed after each wait.
class UpdateTransfer {
  UpdateTransfer({this.idleTimeout = const Duration(seconds: 30),
      this.totalTimeout = const Duration(minutes: 10), this.cancellation});
  final Duration idleTimeout;
  final Duration totalTimeout;
  final UpdateCancellation? cancellation;
  final _elapsed = Stopwatch()..start();
  bool _failed = false;
  bool get stopped => _failed || cancellation?.cancelled == true || _elapsed.elapsed >= totalTimeout;
  Future<T> wait<T>(Future<T> operation) async {
    if (_failed || cancellation?.cancelled == true) {
      // The caller may already have started the future. Consume a late
      // failure instead of letting it escape as an unhandled async error.
      operation.ignore();
      throw UpdateCancelled();
    }
    final remaining = totalTimeout - _elapsed.elapsed;
    if (remaining <= Duration.zero) {
      operation.ignore();
      _failed = true;
      throw TimeoutException('Update transfer deadline exceeded');
    }
    final cancelled = Completer<T>();
    void cancel() { if (!cancelled.isCompleted) cancelled.completeError(UpdateCancelled()); }
    cancellation?._add(cancel);
    try {
      return await Future.any([operation.timeout(remaining < idleTimeout ? remaining : idleTimeout),
          cancelled.future]);
    } catch (_) {
      _failed = true;
      rethrow;
    } finally {
      cancellation?._remove(cancel);
    }
  }
  Stream<List<int>> read(Stream<List<int>> source) async* {
    final iterator = StreamIterator(source);
    try {
      while (await wait(iterator.moveNext())) { yield iterator.current; }
    } finally {
      try {
        await iterator.cancel().timeout(idleTimeout);
      } catch (_) {
        if (!stopped) rethrow; // Preserve the original timeout/cancellation.
      }
    }
  }
}
