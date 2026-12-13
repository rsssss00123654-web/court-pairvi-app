import 'package:flutter/material.dart';

import '../models/case_model.dart';
import '../services/case_import_merge.dart';
import '../services/case_import_people.dart';
import '../services/case_spreadsheet_import.dart';

/// Review takes place before any database writes. Unknown values remain blank.
class CaseImportReviewScreen extends StatefulWidget {
  const CaseImportReviewScreen({super.key, required this.preview, required this.existing});
  final CaseImportPreview preview;
  final List<CaseModel> existing;
  @override
  State<CaseImportReviewScreen> createState() => _CaseImportReviewScreenState();
}
class _CaseImportReviewScreenState extends State<CaseImportReviewScreen> {
  late final List<CaseImportRow> _rows = List.of(widget.preview.rows);
  late final Set<int> _selected = {for (var i = 0; i < _rows.length; i++) i};
  bool _witnesses = true, _accused = true, _remarks = true, _fields = true;
  static const _labels = <String,String>{
    'thana':'थाना','crime_no':'अपराध संख्या','year':'वर्ष','mukadma_no':'वाद संख्या',
    'cnr_no':'CNR','court_name':'न्यायालय','sections':'धारा','parties':'पक्षकार',
    'next_date':'तारीख पेशी (YYYY-MM-DD)','case_stage':'मुकदमे की अवस्था',
    'prosecution_officer':'पैरोकार','remarks':'पैरवी की टिप्पणी',
    'chargesheet_date':'आरोपपत्र दिनांक','cognizance_date':'संज्ञान दिनांक',
    'charge_frame_date':'आरोप तय दिनांक','remaining_witnesses':'शेष गवाह',
    'disposal_status':'निस्तारण स्थिति','disposal_note':'निस्तारण विवरण',
  };
  Future<void> _edit(int index) async {
    final row = _rows[index];
    final map = row.item.toMap();
    final ctrls = {for (final k in _labels.keys)
      k: TextEditingController(text: (map[k] ?? '').toString())};
    final people = List<ImportedCasePerson>.of(row.people);
    final kept = {for (var i=0;i<people.length;i++) i};
    final choices = CaseImportMerge.candidates(row.item, widget.existing);
    int? target = row.targetCaseId;
    bool replaceReviewedFields = false;
    final accepted = await showDialog<bool>(context: context, builder: (ctx) =>
      StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(row.location),
        content: SizedBox(width: double.maxFinite, child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (choices.isNotEmpty) ...[
              const Text('समान मुकदमा — सही रिकॉर्ड चुनें।'),
              DropdownButton<int>(
                isExpanded: true, value: target,
                hint: const Text('मुकदमा चुनें'),
                items: [for(final c in choices) if(c.archivedAtUtc == null)
                  DropdownMenuItem(value:c.id, child: Text('${c.thana} ${c.crimeNo}/${c.year} · ${c.mukadmaNo} · ${c.courtName}', overflow:TextOverflow.ellipsis))],
                onChanged: (v) => refresh(()=>target=v),
              ),
            ],
            if (choices.isNotEmpty)
              CheckboxListTile(
                value:replaceReviewedFields,
                title:const Text('चुने मुकदमे की बदली हुई तारीख/मुख्य जानकारी अपडेट करें'),
                subtitle:const Text('पहचान और पहले से दर्ज निस्तारण नहीं बदलेगा।'),
                onChanged:(v)=>refresh(()=>replaceReviewedFields=v==true),
              ),
            for(final e in ctrls.entries)
              Padding(padding:const EdgeInsets.only(bottom:8),
                child: TextField(controller:e.value, maxLines:e.key=='remarks'?9:1,
                  decoration:InputDecoration(labelText:_labels[e.key],border:const OutlineInputBorder()))),
            const Text('जोड़ने वाले गवाह / अभियुक्त चुनें'),
            for(var i=0;i<people.length;i++)
              CheckboxListTile(value:kept.contains(i),
                title:Text(people[i].reviewText),
                subtitle:Text(people[i].witness?'गवाह':'अभियुक्त'),
                onChanged:(v)=>refresh(()=>v==true?kept.add(i):kept.remove(i))),
          ]),
        )),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('लागू करें')),
        ],
      )));
    if (accepted == true && mounted) {
      final values = <String,dynamic>{...map, for(final e in ctrls.entries) e.key:e.value.text.trim()};
      final fields = <String>{...row.sourceFields,
        for(final e in ctrls.entries) if(e.value.text.trim()!=(map[e.key]??'').toString()) e.key};
      if(values['cnr_no'] is String)values['cnr_no']=(values['cnr_no'] as String).toUpperCase();
      final candidate=CaseModel.fromMap(values);
      final dates=['next_date','chargesheet_date','cognizance_date','charge_frame_date'];
      final validDates=dates.every((k){
        final raw=values[k].toString();
        if(raw.isEmpty)return true;
        final parsed=DateTime.tryParse(raw);
        return parsed!=null && parsed.toIso8601String().substring(0,10)==raw;
      });
      if(!CaseImportMerge.validIdentity(candidate)||!validDates||
         (candidate.cnrNo.isNotEmpty&&!RegExp(r'^[A-Za-z0-9]{16}$').hasMatch(candidate.cnrNo))){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('पहचान, CNR या तारीख अमान्य है। संशोधन लागू नहीं हुआ।')));
      }else{
        final matched=choices.where((c)=>c.id==target).firstOrNull;
        final old=matched?.toMap()??const <String,Object?>{};
        final approved=<String,Object?>{
          if(replaceReviewedFields&&matched!=null)
            for(final k in fields)
              if(const {'next_date','sections','parties','case_stage','prosecution_officer',
                'chargesheet_date','cognizance_date','charge_frame_date','remaining_witnesses',
                'chief_exam','cross_exam','re_exam','next_action'}.contains(k) &&
                values[k]!=old[k] && !CaseImportMerge.blank(values[k])) k:old[k],
        };
        setState(()=>_rows[index]=row.withReview(candidate,
          [for(var i=0;i<people.length;i++)if(kept.contains(i))people[i]],fields,targetId:target,approved:approved));
      }
    }
    for(final c in ctrls.values)c.dispose();
  }
  void _finish(){
    final result=<CaseImportRow>[];
    for(final i in _selected){
      final r=_rows[i];
      final fields=<String>{...r.sourceFields};
      if(!_fields)fields.retainAll({'thana','crime_no','year','mukadma_no','cnr_no','court_name','remarks'});
      if(!_remarks)fields.remove('remarks');
      final map=r.item.toMap();
      for(final k in CaseModel.csvHeaders){
        if(k=='id'||fields.contains(k)||const {'thana','crime_no','year','mukadma_no','cnr_no','court_name'}.contains(k))continue;
        if(k=='remarks'||!_fields)map[k]='';
      }
      result.add(r.withReview(CaseModel.fromMap(map),
        r.people.where((p)=>p.witness?_witnesses:_accused).toList(),
        fields,targetId:r.targetCaseId,approved:r.approvedPrevious));
    }
    Navigator.pop(context,result);
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Import की समीक्षा')),
    body:ListView.builder(
      itemCount:1+widget.preview.issues.length+_rows.length,
      itemBuilder:(context,i){
        if(i==0)return Column(children:[
          ListTile(title:Text('${_rows.length} मुकदमे · ${widget.preview.issues.length} समस्याएँ'),
            subtitle:const Text('भरी हुई पुरानी जानकारी बिना चयन नहीं बदलेगी। अधूरी पहचान या समान मुकदमे की समीक्षा करें।')),
          CheckboxListTile(title:const Text('सभी मुकदमे'),value:_selected.length==_rows.length,
            onChanged:(v)=>setState(()=>v==true?_selected.addAll(List.generate(_rows.length,(i)=>i)):_selected.clear())),
          CheckboxListTile(title:const Text('मुख्य विवरण'),value:_fields,onChanged:(v)=>setState(()=>_fields=v==true)),
          CheckboxListTile(title:const Text('गवाह'),value:_witnesses,onChanged:(v)=>setState(()=>_witnesses=v==true)),
          CheckboxListTile(title:const Text('अभियुक्त'),value:_accused,onChanged:(v)=>setState(()=>_accused=v==true)),
          CheckboxListTile(title:const Text('पैरवी की टिप्पणी'),value:_remarks,onChanged:(v)=>setState(()=>_remarks=v==true)),
        ]);
        if(i<=widget.preview.issues.length)return ListTile(leading:const Icon(Icons.error_outline),title:Text(widget.preview.issues[i-1]));
        final index=i-1-widget.preview.issues.length;
        final r=_rows[index], c=r.item;
        final matches=CaseImportMerge.candidates(c,widget.existing);
        return ExpansionTile(
          leading:Checkbox(value:_selected.contains(index),onChanged:(v)=>setState(()=>v==true?_selected.add(index):_selected.remove(index))),
          title:Text('${c.thana} · ${c.crimeNo}/${c.year}'),
          subtitle:Text('${r.location} · ${matches.isEmpty?"नया":"समान रिकॉर्ड की समीक्षा"}\n${c.mukadmaNo} · ${c.nextDate}'),
          children:[
            ListTile(title:Text('${c.courtName} · ${c.sections}'),subtitle:Text(c.parties)),
            for(final p in r.people) ListTile(dense:true,title:Text(p.reviewText),subtitle:Text(p.witness?'गवाह':'अभियुक्त')),
            if(r.notes.isNotEmpty)Padding(padding:const EdgeInsets.all(8),child:Text(r.notes.join('\n'))),
            if(c.remarks.isNotEmpty)Padding(padding:const EdgeInsets.all(8),child:Text(c.remarks)),
            TextButton(onPressed:()=>_edit(index),child:const Text('विवरण सुधारें / मुकदमा चुनें')),
          ],
        );
      }),
    bottomNavigationBar:SafeArea(child:Padding(padding:const EdgeInsets.all(12),
      child:FilledButton(onPressed:_selected.isEmpty?null:_finish,child:Text('${_selected.length} रिकॉर्ड सुरक्षित करें')))),
  );
}
