import 'dart:async';

/// Serializes in-process read/modify/write operations for each store identity.
/// Queue instances belong to a single learning namespace.
class ParserLearningQueue {
  final _pending = Expando<Future<void>>();

  Future<void> run(Object store, Future<void> Function() work, {
    Duration? timeout,
  }) {
    var expired = false;
    Future<void> perform() async {
      // A request that timed out before reaching the store must not execute.
      if (!expired) await work();
    }

    final prior = _pending[store];
    final job = prior == null
        ? Future<void>.microtask(perform)
        : prior.then<void>((_) => perform(),
            onError: (Object _, StackTrace __) => perform());
    _pending[store] = job;
    // Release the queue only when the real operation finishes. Timing out a
    // Future does not cancel an in-flight native write.
    final observed = job.whenComplete(() {
      if (identical(_pending[store], job)) _pending[store] = null;
    });
    return timeout == null ? observed : observed.timeout(timeout, onTimeout: () {
      expired = true;
      throw TimeoutException('Local learning/settings store is busy', timeout);
    });
  }
}
