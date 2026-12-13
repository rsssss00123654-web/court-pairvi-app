import '../models/case_model.dart';
import '../utils/constants.dart';
import 'case_spreadsheet_import.dart';

/// Same encrypted draft payload as the regular case form. No active case or
/// hearing is created when a source record has insufficient identity.
class CaseImportDraft {
  static String title(CaseModel c) {
    final value=[c.thana,c.crimeNo.isEmpty?'':'${c.crimeNo}/${c.year==0?'':c.year}',
      c.mukadmaNo,c.cnrNo].where((v)=>v.trim().isNotEmpty).join(' · ');
    final title=value.isEmpty?'Import — अधूरा मुकदमा':'Import — $value';
    return title.length>120?title.substring(0,120):title;
  }

  static Map<String,dynamic> payload(CaseImportRow row) {
    final c=row.item;
    var remarks=c.remarks;
    final extra=[
      if(row.sourceFields.contains('pairvi_done_date')&&c.pairviDoneDate.isNotEmpty)
        'पैरवी पूर्ण दिनांक: ${c.pairviDoneDate}',
      if(row.sourceFields.contains('suchna_tag')&&c.suchnaTag.isNotEmpty)
        'सूचना श्रेणी: ${c.suchnaTag}',
      for(final p in row.people)
        if(p.witness&&p.testimonyDate.isNotEmpty)
          'तलब गवाह ${p.name}: ${p.testimonyDate}',
    ];
    if(extra.isNotEmpty)remarks=[if(remarks.isNotEmpty)remarks,...extra].join('\n');
    final listedCourt=AppConstants.courts.contains(c.courtName);
    return {
      'version':1,
      'fields':{
        'thana':c.thana,'cnrNo':c.cnrNo,'mukadmaNo':c.mukadmaNo,
        'crimeNo':c.crimeNo,'year':c.year==0?'':'${c.year}',
        'sections':c.sections,'parties':c.parties,'officer':c.prosecutionOfficer,
        'disposalNote':c.disposalNote,'remarks':remarks,
        'chargesheetDate':c.chargesheetDate,'cognizanceDate':c.cognizanceDate,
        'chargeFrameDate':c.chargeFrameDate,'chiefExam':c.chiefExam,
        'crossExam':c.crossExam,'reExam':c.reExam,'remainingWitnesses':c.remainingWitnesses,
        'nextAction':c.nextAction,'courtName':listedCourt?c.courtName:'अन्य (मैन्युअल लिखें)',
        'customCourt':listedCourt?'':c.courtName,'caseStage':c.caseStage,
        'fileCategory':c.fileCategory,'summonStatus':c.summonStatus,
        'custodyStatus':c.custodyStatus,'disposalStatus':c.disposalStatus,
        'priority':c.priority,'priorityReason':c.priorityReason,
        'pendingSinceDate':c.pendingSinceDate,'nextDate':c.nextDate,
      },
      'accused':[
        for(final p in row.people)if(!p.witness)
          {'name':p.name,'custody':p.custodyStatus,...p.details.toMap()},
      ],
      'witnesses':[
        for(final p in row.people)if(p.witness)
          {'name':p.name,'role':p.role,'phone':p.phone,'examStatus':p.examStatus,
            'summonStatus':p.summonStatus,...p.details.toMap()},
      ],
    };
  }
}
