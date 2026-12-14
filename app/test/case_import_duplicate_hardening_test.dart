import 'package:court_pairvi_register/models/case_model.dart';
import 'package:court_pairvi_register/services/case_import_merge.dart';
import 'package:court_pairvi_register/services/case_spreadsheet_import.dart';
import 'package:court_pairvi_register/utils/case_identity.dart';
import 'package:flutter_test/flutter_test.dart';

const existing = CaseModel(
  id: 14, thana: 'नमूना', crimeNo: '344', year: 2025,
  mukadmaNo: '2785/2026', courtName: 'सीजेएम-18', sections: 'BNS 313',
  parties: 'नमूना पक्ष', caseStage: 'हाजिरी',
  nextDate: '2027-02-15', fileCategory: 'General',
);

void main() {
  test('FIR-only source cannot insert beside complete existing record', () {
    final row = CaseSpreadsheetImport.fromSheets({'Sheet': [
      ['थाना','अपराध संख्या','धारा'],
      ['नमूना','344/2025','313 BNS'],
    ]}).rows.single;
    final matches = CaseImportMerge.candidates(row.item,[existing]);
    expect(matches.single.id,14);
    expect(CaseImportMerge.resolve(row.item,matches).issue,isNotNull);
    expect(CaseImportMerge.separateApproval(row.item,matches),isNull);
    expect(CaseImportMerge.resolve(row.item,matches,targetId:14).existing!.id,14);
    expect(CaseImportMerge.casePatch(existing,row.item,{'next_date','crime_no','year'}),isEmpty);
  });

  test('partial legacy record cannot be bypassed by complete incoming case', () {
    final partial=existing.copyWith(thana:'',mukadmaNo:'',courtName:'',
      crimeNo:'०३४४/२०२५');
    final incoming=existing.copyWith(id:99,cnrNo:'UPAB000000012026');
    final matches=CaseImportMerge.candidates(incoming,[partial]);
    expect(matches.single.id,14);
    expect(CaseImportMerge.resolve(incoming,matches).issue,isNotNull);
    expect(CaseImportMerge.resolve(incoming,matches,targetId:14).existing!.id,14);
  });

  test('Hindi/Latin station spelling is blocked, not automatically merged', () {
    final incoming=existing.copyWith(thana:'Namuna',mukadmaNo:'',courtName:'');
    final matches=CaseImportMerge.candidates(incoming,[existing]);
    expect(matches.single.id,14);
    expect(CaseImportMerge.resolve(incoming,matches).issue,isNotNull);
    expect(CaseImportMerge.resolve(incoming,matches,targetId:14).issue,isNotNull);
    expect(CaseImportMerge.separateApproval(incoming,matches),isNull);
    final corrected=incoming.copyWith(thana:'नमूना');
    expect(CaseImportMerge.resolve(corrected,
      CaseImportMerge.candidates(corrected,[existing]),targetId:14).existing!.id,14);
  });

  test('same normalized docket is flagged even if FIR differs', () {
    final incoming=existing.copyWith(crimeNo:'345',courtName:'CJM 18',
      mukadmaNo:'02785/26');
    final matches=CaseImportMerge.candidates(incoming,[existing]);
    expect(matches.single.id,14);
    expect(CaseImportMerge.resolve(incoming,matches).issue,isNotNull);
    expect(CaseImportMerge.separateApproval(incoming,matches),isNull);
    expect(CaseImportMerge.resolve(incoming,matches,targetId:14).issue,isNotNull);
  });

  test('complete normalized repeat reuses original ID and preserves hearing date', () {
    final incoming=existing.copyWith(crimeNo:'0344',courtName:'CJM-18',
      mukadmaNo:'02785/2026',nextDate:'2027-03-02');
    final matches=CaseImportMerge.candidates(incoming,[existing]);
    expect(CaseImportMerge.resolve(incoming,matches).existing!.id,14);
    expect(CaseImportMerge.casePatch(existing,incoming,{'next_date'}),isEmpty);
  });

  test('different station requires explicit current snapshot approval', () {
    final incoming=existing.copyWith(id:99,thana:'दूसरा थाना',
      mukadmaNo:'',courtName:'');
    final matches=CaseImportMerge.candidates(incoming,[existing]);
    expect(CaseImportMerge.resolve(incoming,matches).issue,isNotNull);
    final approval=CaseImportMerge.separateApproval(incoming,matches);
    expect(approval,isNotNull);
    expect(CaseImportMerge.resolve(incoming,matches,approvedSeparate:approval).issue,isNull);
    final updated=existing.copyWith(thana:'बदला थाना');
    expect(CaseImportMerge.resolve(incoming,[updated],approvedSeparate:approval).issue,isNotNull);
    final newCollision=incoming.copyWith(id:101);
    expect(CaseImportMerge.resolve(incoming,[existing,newCollision],approvedSeparate:approval).issue,isNotNull);
  });

  test('distinct valid CNRs or FIR districts can be separate cases', () {
    final a=existing.copyWith(cnrNo:'UPAB000000012026');
    final b=existing.copyWith(id:99,cnrNo:'UPAB000000022026',mukadmaNo:'2790/2026');
    expect(CaseImportMerge.candidates(b,[a]),isEmpty);
    final sameDocket=b.copyWith(mukadmaNo:a.mukadmaNo);
    expect(CaseImportMerge.candidates(sameDocket,[a]),hasLength(1));
    expect(CaseImportMerge.resolve(sameDocket,[a]).issue,isNotNull);
    final districtA=existing.copyWith(remarks:CaseIdentity.districtLabel+'जनपद क');
    final districtB=existing.copyWith(remarks:CaseIdentity.districtLabel+'जनपद ख');
    expect(CaseImportMerge.candidates(districtB,[districtA]),isEmpty);
  });

  test('archive and multiple candidates are never updated automatically', () {
    final archived=existing.copyWith(archivedAtUtc:'2026-12-01T00:00:00Z');
    expect(CaseImportMerge.resolve(existing,[archived]).issue,isNotNull);
    expect(CaseImportMerge.resolve(existing,[archived],targetId:14).issue,isNotNull);
    final partial=existing.copyWith(id:15,mukadmaNo:'',courtName:'');
    expect(CaseImportMerge.resolve(existing,[existing,partial]).issue,isNotNull);
    expect(CaseImportMerge.resolve(existing,[existing,partial],targetId:14).existing!.id,14);
    expect(CaseImportMerge.resolve(existing,[existing,partial],targetId:15).issue,isNotNull);
  });

  test('incomplete repeat groups only inside same newly imported table', () {
    final partial=existing.copyWith(mukadmaNo:'',courtName:'');
    final matches=CaseImportMerge.candidates(partial,[partial]);
    expect(CaseImportMerge.resolve(partial,matches).issue,isNotNull);
    expect(CaseImportMerge.resolve(partial,matches,sameTableNewCase:true).existing!.id,14);
    expect(CaseImportMerge.resolve(partial,[]).issue,isNull);
  });

  test('unknown year with same station is not silently inserted', () {
    final old=existing.copyWith(year:0,mukadmaNo:'',courtName:'');
    expect(CaseImportMerge.candidates(existing,[old]),hasLength(1));
    expect(CaseImportMerge.resolve(existing,[old]).issue,isNotNull);
    expect(CaseImportMerge.candidates(existing,[old.copyWith(year:2024)]),isEmpty);
  });
}
