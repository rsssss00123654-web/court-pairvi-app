import 'package:flutter/material.dart';
import 'case_import_mapping_screen.dart';
import '../models/person_details.dart';
import '../utils/case_identity.dart';
import '../utils/legal_alias_parser.dart';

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
  late CaseImportPreview _preview=widget.preview;
  late final List<CaseImportRow> _rows=List.of(_preview.rows);
  late final Set<int> _selected={
    for(var i=0;i<_rows.length;i++)i,
  };
  bool _witnesses=true,_accused=true,_remarks=true,_drafts=true;
  static const _identity={'thana','crime_no','year','mukadma_no','cnr_no','court_name'};
  static final _labels={
    for(final e in CaseSpreadsheetImport.fieldLabels.entries)
      if(CaseModel.csvHeaders.contains(e.key)) e.key:e.value,
  };
  late final Set<String> _fields={..._labels.keys}..remove('remarks');

  Future<void> _mapColumns() async {
    final next=await Navigator.of(context).push<CaseImportPreview>(MaterialPageRoute(
      builder:(_)=>CaseImportMappingScreen(preview:_preview)));
    if(!mounted||next==null)return;
    setState((){
      _preview=next;
      _rows..clear()..addAll(next.rows);
      _selected..clear()..addAll([
        for(var i=0;i<_rows.length;i++)if(_drafts||CaseImportMerge.validSourceIdentity(_rows[i].item))i,
      ]);
    });
  }

  Future<void> _selectFields() async {
    final chosen={..._fields};
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(
      builder:(ctx,refresh)=>AlertDialog(
        title:const Text('Import में कौन-से कॉलम रखें?'),
        content:SizedBox(width:double.maxFinite,child:ListView(
          shrinkWrap:true,children:[
            const Text('सही मुकदमे की पहचान के लिए पहचान संबंधी कॉलम हमेशा रखे जाएँगे।'),
            for(final e in _labels.entries)
              if(e.key!='remarks')CheckboxListTile(value:chosen.contains(e.key)||_identity.contains(e.key),
                title:Text(e.value),
                onChanged:_identity.contains(e.key)?null:(v)=>refresh((){if(v==true){chosen.add(e.key);}else{chosen.remove(e.key);}})),
          ],
        )),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('लागू करें')),
        ],
      )));
    if(mounted&&ok==true)setState(()=>_fields..clear()..addAll(chosen));
  }

  Future<ImportedCasePerson?> _editPerson(ImportedCasePerson p) async {
    final storedPno=LegalAliasParser.pno(p.name);
    final c=<String,TextEditingController>{
      'name':TextEditingController(text:storedPno==null?p.name:LegalAliasParser.withoutPno(p.name)),
      'pno':TextEditingController(text:storedPno??''),
      'phone':TextEditingController(text:p.phone),
      'role':TextEditingController(text:p.role),
      for(final e in p.details.toMap().entries)e.key:TextEditingController(text:e.value),
    };
    var approvePno=p.approvePnoEnrichment;
    final result=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(
      builder:(dialog,refresh)=>AlertDialog(
      title:Text(p.witness?'गवाह की जानकारी सुधारें':'अभियुक्त की जानकारी सुधारें'),
      content:SizedBox(width:double.maxFinite,child:SingleChildScrollView(child:Column(children:[
        for(final e in c.entries)
          if(p.witness||!const {'phone','role'}.contains(e.key))
            Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:e.value,
              onChanged:e.key=='name'||e.key=='pno'?(_)=>refresh(()=>approvePno=false):null,
              keyboardType:e.key=='phone'?TextInputType.phone:e.key=='pno'?TextInputType.number:TextInputType.text,
              decoration:InputDecoration(labelText:PersonDetails.labels[e.key]??const
                {'name':'नाम','pno':'PNO','role':'पद / भूमिका','phone':'मोबाइल'}[e.key]))),
        CheckboxListTile(
          key:const ValueKey('case-import-approve-pno'),
          value:approvePno,
          title:const Text('पुराने मेल खाते व्यक्ति में यह सत्यापित PNO जोड़ें'),
          subtitle:const Text('नाम और पहचान की पुष्टि होने पर ही। पुराना मोबाइल नहीं बदलेगा।'),
          onChanged:ImportedCasePerson.normalizedPno(c['pno']!.text)==null
            ?null:(value)=>refresh(()=>approvePno=value==true),
        ),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('ठीक'))],
    )));
    final values={for(final e in c.entries)e.key:e.value.text.trim()};
    for(final controller in c.values)controller.dispose();
    if(result!=true)return null;
    final rawName=values['name']!, rawPhone=values['phone']!, rawPno=values['pno']!;
    final phone=ImportedCasePerson.normalizedPhone(rawPhone);
    final pno=ImportedCasePerson.normalizedPno(rawPno);
    final name=LegalAliasParser.withPno(rawName,pno);
    if(rawName.isEmpty||LegalAliasParser.pno(rawName)!=null||name.length>120||
        (rawPhone.isNotEmpty&&phone==null)||(rawPno.isNotEmpty&&pno==null)){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('नाम, PNO या मोबाइल नंबर अमान्य है।')));
      return null;
    }
    return ImportedCasePerson(witness:p.witness,name:name,details:PersonDetails.fromMap(values),
      phone:phone??'',role:values['role']!,examStatus:p.examStatus,testimonyDate:p.testimonyDate,
      summonStatus:p.summonStatus,custodyStatus:p.custodyStatus,linkedToCaseDate:p.linkedToCaseDate)
      .withPnoReview(approvePno);
  }
  Future<void> _edit(int index) async {
    final row = _rows[index];
    final map = row.item.toMap();
    final ctrls = {for (final k in _labels.keys)
      k: TextEditingController(text: (map[k] ?? '').toString())};
    final people = List<ImportedCasePerson>.of(row.people);
    final kept = {for (var i=0;i<people.length;i++) i};
    CaseModel current()=>CaseModel.fromMap(
      {...map,for(final e in ctrls.entries)e.key:e.value.text.trim()});
    List<CaseModel> choices()=>CaseImportMerge.candidates(current(),widget.existing);
    int? target=row.targetCaseId;
    String? separate=row.approvedSeparate;
    const overridable={'next_date','sections','parties','case_stage','prosecution_officer',
      'chargesheet_date','cognizance_date','charge_frame_date','remaining_witnesses',
      'chief_exam','cross_exam','re_exam','next_action'};
    final acceptedFields=<String>{...row.approvedPrevious.keys};
    final accepted = await showDialog<bool>(context: context, builder: (ctx) =>
      StatefulBuilder(builder:(ctx,refresh){
        final item=current();
        final matches=choices();
        if(target!=null&&!matches.any((c)=>c.id==target&&CaseImportMerge.canChooseExisting(item,c,matches))){
          target=null;acceptedFields.clear();
        }
        final separation=CaseImportMerge.separateApproval(item,matches);
        if(separate!=separation)separate=null;
        final matched=matches.where((c)=>c.id==target).firstOrNull;
        final previous=matched?.toMap()??const <String,dynamic>{};
        return AlertDialog(
        title: Text(row.location),
        content: SizedBox(width: double.maxFinite, child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (matches.isNotEmpty) ...[
              const Text('संभावित समान मुकदमा — नया रिकॉर्ड स्वतः नहीं बनेगा।', style: TextStyle(fontWeight: FontWeight.bold)),
              for(final c in matches)
                ListTile(
                  contentPadding: EdgeInsets.zero, dense: true,
                  title: Text('रिकॉर्ड #${c.id} · ${c.thana} · ${c.crimeNo}/${c.year}'),
                  subtitle: Text('${c.mukadmaNo} · ${c.courtName}\nCNR: ${c.cnrNo.isEmpty ? "उपलब्ध नहीं" : c.cnrNo}'
                    '\n${c.archivedAtUtc != null ? "आर्काइव — बदलाव नहीं" : CaseImportMerge.identityConflict(item,c) ? "पहचान अलग — पहले मूल विवरण जाँचें" : "संभावित मिलान"}'),
                ),
              DropdownButton<int>(
                key: const ValueKey('case-import-existing-target'),
                isExpanded: true, value: target,
                hint: const Text('पुराना मुकदमा चुनें'),
                items: [for(final c in matches) if(CaseImportMerge.canChooseExisting(item,c,matches))
                  DropdownMenuItem(value:c.id, child: Text('#${c.id} ${c.thana} ${c.crimeNo}/${c.year} · ${c.mukadmaNo} · ${c.courtName}', overflow:TextOverflow.ellipsis))],
                onChanged: (value) => refresh((){target=value;separate=null;acceptedFields.clear();}),
              ),
              if(separation!=null)
                CheckboxListTile(
                  key: const ValueKey('case-import-confirm-separate'),
                  value: separate==separation,
                  title: const Text('मूल दस्तावेज़ जाँच लिया: यह वास्तविक अलग थाना / वाद है'),
                  subtitle: const Text('केवल अलग वर्तनी या खाली कॉलम के कारण नया मुकदमा न बनाएँ।'),
                  onChanged: (value)=>refresh((){separate=value==true?separation:null;if(value==true){target=null;acceptedFields.clear();}}),
                )
              else
                const Text('अलग पहचान साबित न होने पर पुराना मुकदमा चुनें, सही पहचान भरें या इसे ड्राफ्ट में रखें।'),
            ],
            if(matched!=null)...[
              const Text('पुराने और नए अलग मानों को देखें। केवल टिक किए हुए मान बदलेंगे।'),
              for(final k in overridable)
                if(ctrls.containsKey(k)&&!CaseImportMerge.blank(previous[k])&&
                    ctrls[k]!.text.trim().isNotEmpty&&ctrls[k]!.text.trim()!=previous[k].toString())
                  CheckboxListTile(value:acceptedFields.contains(k),
                    title:Text(_labels[k]??k),
                    subtitle:Text('पुराना: ${previous[k]}\nनया: ${ctrls[k]!.text.trim()}'),
                    onChanged:(v)=>refresh((){if(v==true){acceptedFields.add(k);}else{acceptedFields.remove(k);}})),
            ],
            for(final e in ctrls.entries)
              Padding(padding:const EdgeInsets.only(bottom:8),
                child: TextField(controller:e.value, maxLines:e.key=='remarks'?9:1,
                  keyboardType:const {'year','crime_no','remaining_witnesses'}.contains(e.key)?TextInputType.number:TextInputType.text,
                  onChanged:(_)=>refresh((){
                    acceptedFields.remove(e.key);
                    if(_identity.contains(e.key)||e.key=='remarks'){separate=null;acceptedFields.clear();}
                  }),
                  decoration:InputDecoration(labelText:_labels[e.key],border:const OutlineInputBorder()))),
            const Text('जोड़ने वाले गवाह / अभियुक्त चुनें'),
            for(var i=0;i<people.length;i++)
              Row(children:[
                Expanded(child:CheckboxListTile(value:kept.contains(i),
                  title:Text(people[i].reviewText),
                  subtitle:Text([people[i].witness?'गवाह':'अभियुक्त',people[i].examStatus,people[i].summonStatus,people[i].custodyStatus,people[i].testimonyDate].where((v)=>v.isNotEmpty).join(' · ')),
                  onChanged:(v)=>refresh(()=>v==true?kept.add(i):kept.remove(i)))),
                IconButton(tooltip:'नाम / पता सुधारें',icon:const Icon(Icons.edit_outlined),onPressed:()async{
                  final edited=await _editPerson(people[i]);
                  if(edited!=null&&ctx.mounted)refresh(()=>people[i]=edited);
                }),
              ]),
          ]),
        )),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('लागू करें')),
        ],
      );}));
    if (accepted == true && mounted) {
      final values = <String,dynamic>{...map, for(final e in ctrls.entries) e.key:e.value.text.trim()};
      final fields = <String>{...row.sourceFields,
        for(final e in ctrls.entries) if(e.value.text.trim()!=(map[e.key]??'').toString()) e.key};
      if(values['cnr_no'] is String)values['cnr_no']=(values['cnr_no'] as String).toUpperCase();
      final candidate=CaseModel.fromMap(values);
      final dates=['next_date','chargesheet_date','cognizance_date','charge_frame_date','pairvi_done_date','pending_since_date'];
      final validDates=dates.every((k){
        final raw=values[k].toString();
        if(raw.isEmpty)return true;
        final parsed=DateTime.tryParse(raw);
        return parsed!=null && parsed.toIso8601String().substring(0,10)==raw;
      });
      final errors=CaseImportMerge.validateFields(values);
      if(errors.isNotEmpty||!validDates||
         (candidate.cnrNo.isNotEmpty&&!RegExp(r'^[A-Za-z0-9]{16}$').hasMatch(candidate.cnrNo))){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('अमान्य जानकारी: ${errors.join(", ")}। संशोधन लागू नहीं हुआ।')));
      }else{
        final matched=choices().where((c)=>c.id==target).firstOrNull;
        final old=matched?.toMap()??const <String,Object?>{};
        final approved=<String,Object?>{
          if(matched!=null)
            for(final k in acceptedFields)
              if(overridable.contains(k)&&values[k]!=old[k]&&!CaseImportMerge.blank(values[k]))k:old[k],
        };
        setState((){_rows[index]=row.withReview(candidate,
          [for(var i=0;i<people.length;i++)if(kept.contains(i))
            if(people[i].linkedToCaseDate&&candidate.nextDate!=row.item.nextDate)
              people[i].withTestimonyDate('')
            else people[i]],fields,targetId:target,approved:approved,separate:separate);if(_drafts||CaseImportMerge.validSourceIdentity(candidate)){_selected.add(index);}else{_selected.remove(index);}});
      }
    }
    for(final c in ctrls.values)c.dispose();
  }
  Map<int,List<String>> _selectedHearingConflicts(){
    if(!_fields.contains('next_date'))return const {};
    final indexes=_selected.toList(growable:false);
    return {for(final e in CaseImportMerge.batchHearingConflicts(
        indexes.map((i)=>(item:_rows[i].item,sourceTable:_rows[i].sourceTable))).entries)
      indexes[e.key]:e.value};
  }

  void _finish(){
    final hearingConflicts=_selectedHearingConflicts();
    if(!_drafts&&hearingConflicts.isNotEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('अलग पेशी तारीखें हैं। तारीख सही करें, एक पंक्ति चुनें या ड्राफ्ट में रखें।')));
      return;
    }
    final result=<CaseImportRow>[];
    for(final i in _selected){
      final r=_rows[i];
      final fields=<String>{...r.sourceFields};
      final draft=!CaseImportMerge.validSourceIdentity(r.item)||hearingConflicts.containsKey(i);
      if(draft&&!_drafts)continue;
      fields.retainAll({..._fields,..._identity,'remarks'});
      if(!_remarks)fields.remove('remarks');
      final map=r.item.toMap();
      for(final k in CaseModel.csvHeaders){
        if(k=='id'||fields.contains(k)||_identity.contains(k))continue;
        if(k=='remarks'||!_fields.contains(k))map[k]='';
      }
      if(!_fields.contains('priority') ||
          (const {'high','low'}.contains(map['priority'])&&CaseImportMerge.blank(map['priority_reason']))){
        map['priority']='normal';
        fields.remove('priority');
      }
      // Explicit source FIR district is part of safe identity comparison;
      // retain just this line even when ordinary remarks are deselected.
      if(!_remarks){
        map['remarks']=CaseIdentity.districtRemarks(r.item.remarks);
        if(map['remarks'].toString().isNotEmpty)fields.add('remarks');
      }
      result.add(r.withReview(CaseModel.fromMap(map),
        r.people.where((p)=>p.witness?_witnesses:_accused).map((p)=>p.linkedToCaseDate&&!fields.contains('next_date')?p.withTestimonyDate(''):p).toList(),
        fields,targetId:r.targetCaseId,approved:r.approvedPrevious,draft:draft,retain:_drafts,separate:r.approvedSeparate));
    }
    Navigator.pop(context,result);
  }
  @override
  Widget build(BuildContext context){
    final hearingConflicts=_selectedHearingConflicts();
    return Scaffold(
    appBar:AppBar(title:const Text('Import की समीक्षा')),
    body:ListView.builder(
      itemCount:1+_preview.issues.length+_rows.length,
      itemBuilder:(context,i){
        if(i==0)return Column(children:[
          ListTile(title:Text('${_rows.length} मुकदमे · ${_preview.issues.length} समस्याएँ'),
            subtitle:const Text('संदिग्ध मुकदमा दोबारा नहीं जोड़ा जाएगा। सही पुराना रिकॉर्ड चुनें; अनसुलझी पहचान ड्राफ्ट में रहेगी या छोड़ी जाएगी। भरे हुए पुराने मान बिना अनुमति नहीं बदलेंगे।')),
          if(hearingConflicts.isNotEmpty)
            ListTile(
              key:const ValueKey('case-import-batch-hearing-conflicts'),
              leading:const Icon(Icons.warning_amber_outlined),
              title:Text('${hearingConflicts.length} पंक्तियों में एक मुकदमे की अलग पेशी तारीखें'),
              subtitle:Text(_drafts
                ?'सही तारीख की पुष्टि तक ये पंक्तियाँ केवल ड्राफ्ट में सुरक्षित होंगी।'
                :'आयात से पहले तारीख सही करें या टकराने वाली पंक्ति का चयन हटाएँ।'),
            ),
          if(_preview.sourceSheets.isNotEmpty)
            ListTile(leading:const Icon(Icons.table_chart_outlined),title:const Text('कॉलम पहचान बदलें'),
              subtitle:const Text('नई पहचान लगाने पर पिछली Preview editing रीसेट होगी।'),
              onTap:_mapColumns),
          CheckboxListTile(title:const Text('अधूरी या संदिग्ध पहचान ड्राफ्ट में रखें'),value:_drafts,
            subtitle:const Text('ड्राफ्ट सक्रिय मुकदमा नहीं बनेगा; बाद में पहचान जाँचें।'),
            onChanged:(v)=>setState((){
              _drafts=v==true;
              if(!_drafts)_selected.removeWhere((i)=>!CaseImportMerge.validSourceIdentity(_rows[i].item));
            })),
          CheckboxListTile(title:const Text('सभी उपलब्ध रिकॉर्ड'),value:_selected.length==_rows.where((r)=>_drafts||CaseImportMerge.validSourceIdentity(r.item)).length&&_selected.isNotEmpty,
            onChanged:(v)=>setState((){_selected.clear();if(v==true)_selected.addAll([
              for(var i=0;i<_rows.length;i++)if(_drafts||CaseImportMerge.validSourceIdentity(_rows[i].item))i,
            ]);})),
          ListTile(title:const Text('Import के कॉलम चुनें'),subtitle:Text('${_fields.length} मुख्य कॉलम'),trailing:const Icon(Icons.checklist),onTap:_selectFields),
          CheckboxListTile(title:const Text('गवाह'),value:_witnesses,onChanged:(v)=>setState(()=>_witnesses=v==true)),
          CheckboxListTile(title:const Text('अभियुक्त'),value:_accused,onChanged:(v)=>setState(()=>_accused=v==true)),
          CheckboxListTile(title:const Text('पैरवी की टिप्पणी'),value:_remarks,onChanged:(v)=>setState(()=>_remarks=v==true)),
        ]);
        if(i<=_preview.issues.length)return ListTile(leading:const Icon(Icons.error_outline),title:Text(_preview.issues[i-1]));
        final index=i-1-_preview.issues.length;
        final r=_rows[index], c=r.item;
        final matches=CaseImportMerge.candidates(c,widget.existing);
        final decision=CaseImportMerge.resolve(c,matches,targetId:r.targetCaseId,approvedSeparate:r.approvedSeparate);
        final incomplete=!CaseImportMerge.validSourceIdentity(c);
        final dates=hearingConflicts[index];
        final label=dates!=null?'पेशी तारीख टकराव: ${dates.join(" / ")}':
          incomplete?'अधूरा — ड्राफ्ट':
          decision.issue!=null?'संदिग्ध समान मुकदमा — नया रिकॉर्ड रोका गया':
          decision.existing!=null?'मौजूदा मुकदमा #${decision.existing!.id} — अपडेट / अपरिवर्तित':
          matches.isNotEmpty?'अलग मुकदमा — पुष्टि की गई':'नया मुकदमा';
        return ExpansionTile(
          leading:Checkbox(value:_selected.contains(index),onChanged:!_drafts&&!CaseImportMerge.validSourceIdentity(c)?null:(v)=>setState(()=>v==true?_selected.add(index):_selected.remove(index))),
          title:Text('${c.thana} · ${c.crimeNo}/${c.year}'),
          subtitle:Text('${r.location} · $label\n${c.mukadmaNo} · ${c.nextDate}', style: decision.issue!=null || dates!=null
             ? TextStyle(color:Theme.of(context).colorScheme.error) : null),
          children:[
            ListTile(title:Text('${c.courtName} · ${c.sections}'),subtitle:Text(c.parties)),
            for(final p in r.people) ListTile(dense:true,title:Text(p.reviewText),subtitle:Text([p.witness?'गवाह':'अभियुक्त',p.examStatus,p.summonStatus,p.custodyStatus,p.testimonyDate].where((v)=>v.isNotEmpty).join(' · '))),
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
}
