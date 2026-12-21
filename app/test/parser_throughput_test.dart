import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/case_text_entry.dart';
import 'package:court_pairvi_register/utils/dak_ocr_parser.dart';

/// Synthetic repeatable workload; reports timing but never imposes a flaky
/// wall-clock limit on different CI machines. Actual device OCR is separate.
void main() {
  test('offline parsing throughput for repeated synthetic court records', () {
    const caseText='मुकदमा संख्या: 18/2026\nअपराध संख्या: 52/2025\nधारा: 323 IPC\nथाना: नमूना\nतारीख पेशी: 15/12/2026';
    const dakText='आत्मसमर्पण प्रार्थना पत्र\nअपराध संख्या: 25/2026\nन्यायालय: CJM-18\nआवेदक: नमूना\nनियत तिथि: 15/12/26';
    final timer=Stopwatch()..start();
    for(var i=0;i<100;i++){
      expect(CaseTextEntry.parse(caseText).proposal.value('crime_no'),'52');
      expect(DakOcrParser.parse(dakText).fields['crime_no'],'25/2026');
    }
    timer.stop();
    debugPrint('Parser benchmark: 200 synthetic records in ${timer.elapsedMilliseconds} ms');
  });
}
