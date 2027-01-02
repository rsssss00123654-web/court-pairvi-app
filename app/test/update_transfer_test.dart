import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/update_transfer.dart';

void main() {
  test('CP-006 stalled body has an idle deadline', () async {
    final body = StreamController<List<int>>();
    final transfer = UpdateTransfer(idleTimeout: const Duration(milliseconds: 30),
        totalTimeout: const Duration(seconds: 1));
    await expectLater(transfer.read(body.stream).toList(), throwsA(isA<TimeoutException>()));
    await body.close();
  });
  test('CP-006 continuous trickle still reaches the total deadline', () async {
    final transfer = UpdateTransfer(idleTimeout: const Duration(seconds: 1),
        totalTimeout: const Duration(milliseconds: 70));
    final body = Stream<List<int>>.periodic(const Duration(milliseconds: 5), (_) => [1]);
    await expectLater(transfer.read(body).toList(), throwsA(isA<TimeoutException>()));
  });
  test('CP-006 cancellation wakes a pending body read', () async {
    final cancellation = UpdateCancellation();
    final body = StreamController<List<int>>();
    final result = UpdateTransfer(cancellation: cancellation).read(body.stream).toList();
    final expectation = expectLater(result, throwsA(isA<UpdateCancelled>()));
    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    await expectation;
    await body.close();
  });
  test('pre-cancelled transfer consumes a late operation failure', () async {
    final cancellation = UpdateCancellation()..cancel();
    final operation = Completer<int>();
    await expectLater(UpdateTransfer(cancellation: cancellation).wait(operation.future),
        throwsA(isA<UpdateCancelled>()));
    operation.completeError(StateError('late operation failed'));
    await Future<void>.delayed(Duration.zero);
  });
  test('CP-006 ordinary bounded bytes survive unchanged', () async {
    final bytes = await UpdateTransfer().read(Stream.fromIterable([[1, 2], [3]])).toList();
    expect(bytes, [[1, 2], [3]]);
  });
}
