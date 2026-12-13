import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_record.dart';
import '../lib/models/dak_intake.dart';
import '../lib/services/dak_intake_service.dart';
import '../lib/utils/dak_quick_edit.dart';
void main() {
  const original = DakRecord(id: 1, receivedDate:'2026-12-13',
    category:DakCategory.witnessSummons, fields:{'crime_no':'125/2026'},
    sourceText:'मूल पत्र', informationText:'पुरानी सूचना', notes:'पहले');
  test('quick edit changes only selected safe field and preserves original evidence', () {
    final next = DakQuickEdit.apply(original,'information_text','नई सूचना','v2');
    expect(next.informationText,'नई सूचना');
    expect(next.sourceText,original.sourceText);
    expect(next.fields,original.fields);
    expect(next.notes,original.notes);
    expect(DakQuickEdit.apply(next,'information_text',original.informationText,'v3').informationText,
      original.informationText);
    expect(() => DakQuickEdit.apply(original,'crime_no','999','v2'),throwsArgumentError);
    expect(() => DakQuickEdit.apply(original,'notes',List.filled(5001,'x').join(),'v2'),throwsFormatException);
  });
  test('edited draft cannot be replaced by new recognition', () {
    final candidate = DakIntakeCandidate(category:DakCategory.witnessSummons,
      fields:{'crime_no':'125/2026'}, originalText:'मूल पत्र');
    DakIntakeDraft make(DakRecord record, {bool reviewed=false}) => DakIntakeDraft(
      id:1,batchId:1,candidate:candidate,record:record,sourcePages:{},
      reviewed:reviewed,updatedAt:'v1');
    final initial = original.copyWith(notes:'',informationText:'मूल पत्र');
    expect(make(initial).hasReviewWork,isFalse);
    expect(make(initial,reviewed:true).hasReviewWork,isTrue);
    expect(make(initial.copyWith(fields:{'crime_no':'126/2026'})).hasReviewWork,isTrue);
    expect(make(initial.copyWith(informationText:'सुधारा पाठ')).hasReviewWork,isTrue);
  });
}
