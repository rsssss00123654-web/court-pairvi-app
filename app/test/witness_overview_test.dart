import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/models/witness_overview.dart';

void main() {
  test('reminder offsets are bounded, unique and sorted', () {
    expect(WitnessOverview.parseOffsets('1,7,3'), [7,3,1]);
    expect(() => WitnessOverview.parseOffsets('1,1'), throwsFormatException);
    expect(() => WitnessOverview.parseOffsets('366'), throwsFormatException);
  });
  test('testimony reminder dates recalculate in IST', () {
    expect(WitnessOverview.reminderTimes('2026-12-20', [7,3,1]),
        [DateTime.utc(2026,12,13,3,30), DateTime.utc(2026,12,17,3,30),
         DateTime.utc(2026,12,19,3,30)]);
    expect(WitnessOverview.reminderTimes('2026-12-21', [1]).single,
        DateTime.utc(2026,12,20,3,30));
  });
  test('CSV escapes formula injection and quotes', () {
    expect(WitnessOverview.csvCell('=1+1'), '"\'=1+1"');
    expect(WitnessOverview.csvCell('राम,"कुमार"'), '"राम,""कुमार"""');
  });
}
