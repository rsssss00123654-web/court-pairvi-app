/// Serializes in-process read/modify/write operations for each store identity.
/// Queue instances belong to a single learning namespace.
class ParserLearningQueue {
  final _pending = Expando<Future<void>>();

  Future<void> run(Object store, Future<void> Function() work) async {
    final prior = _pending[store];
    final job = prior == null
        ? Future<void>.sync(work)
        : prior.then<void>((_) => work(),
            onError: (Object _, StackTrace __) => work());
    _pending[store] = job;
    try {
      await job;
    } finally {
      if (identical(_pending[store], job)) _pending[store] = null;
    }
  }
}
