import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/utils/dak_learning.dart';
import '../lib/utils/parser_learning_queue.dart';

void main() {
  test('timed out native write keeps its queue lock until actually finished', () async {
    final queue = ParserLearningQueue();
    final store = Object();
    final release = Completer<void>();
    final started = Completer<void>();
    final writes = <String>[];
    final first = queue.run(store, () async {
      started.complete();
      await release.future;
      writes.add('old');
    }, timeout: const Duration(milliseconds: 30));
    final timedOut = expectLater(first, throwsA(isA<TimeoutException>()));
    await started.future;
    await timedOut;
    await expectLater(queue.run(store, () async {
      writes.add('expired');
    }, timeout: const Duration(milliseconds: 30)), throwsA(isA<TimeoutException>()));
    expect(writes, isEmpty);
    final next = queue.run(store, () async { writes.add('new'); });
    release.complete();
    await next;
    expect(writes, ['old', 'new']);
  });

  test('adding and deleting labels does not lose confirmed court aliases', () {
    const c = DakCategory.witnessSummons;
    final first = DakLearning.empty.addCourt(c,'सीजेएम 18','CJM-18');
    final second = first.add(c,'अपराध क्रमांक','crime_no');
    expect(second.courtValue(c,'सीजेएम 18'),'CJM-18');
    expect(second.remove(c,'अपराध क्रमांक').courtValue(c,'सीजेएम 18'),'CJM-18');
    expect(second.removeCourt(c,'सीजेएम 18').forCategory(c)['अपराध क्रमांक'],'crime_no');
  });
}
