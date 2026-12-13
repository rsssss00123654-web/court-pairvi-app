import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../services/case_spreadsheet_import.dart';

CaseImportPreview _remapFile(({CaseImportPreview preview, Map<String,CaseImportMapping> mappings}) data) =>
    CaseSpreadsheetImport.remap(data.preview,data.mappings);

/// Local mapping of an unfamiliar table: keep unknown columns as remarks.
class CaseImportMappingScreen extends StatefulWidget {
  const CaseImportMappingScreen({super.key,required this.preview});
  final CaseImportPreview preview;

  @override
  State<CaseImportMappingScreen> createState()=>_CaseImportMappingScreenState();
}

class _CaseImportMappingScreenState extends State<CaseImportMappingScreen>{
  static const _keep='__remarks_only__';
  late final Map<String,CaseImportMapping> _mappings=Map.of(widget.preview.mappings);
  late final List<String> _names=widget.preview.sourceSheets.keys.toList();
  late String _sheet=_names.first;
  late int _header=_initialHeader(_sheet);
  late final TextEditingController _headerController=TextEditingController(text:'${_header+1}');
  Map<int,String?> _columns={};
  bool _changed=false,_busy=false;

  List<List<String>> get _rows=>widget.preview.sourceSheets[_sheet]!;
  int get _width=>_rows.fold<int>(0,(n,r)=>r.length>n?r.length:n);
  int _initialHeader(String name){
    final saved=_mappings[name];
    if(saved!=null)return saved.headerRow;
    final rows=widget.preview.sourceSheets[name]!;
    if(rows.isEmpty)return -1;
    var best=0,score=0;
    for(var i=0;i<rows.length&&i<200;i++){
      final count=rows[i].map(CaseSpreadsheetImport.detectColumn).whereType<String>().toSet().length;
      if(count>score){best=i;score=count;}
    }
    return best;
  }

  @override
  void initState(){
    super.initState();
    _loadColumns();
  }

  void _loadColumns(){
    final stored=_mappings[_sheet];
    _columns={
      for(var c=0;c<_width;c++)
        c:stored!=null&&stored.headerRow==_header&&stored.columns.containsKey(c)
            ?stored.columns[c]
            :_header>=0&&c<_rows[_header].length
                ?CaseSpreadsheetImport.detectColumn(_rows[_header][c]):null,
    };
  }

  void _saveCurrent(){
    if(_changed)_mappings[_sheet]=CaseImportMapping(_header,Map.of(_columns));
  }

  void _changeSheet(String? name){
    if(name==null||name==_sheet)return;
    setState((){
      _saveCurrent();
      _sheet=name;
      _header=_initialHeader(name);
      _headerController.text='${_header+1}';
      _changed=false;
      _loadColumns();
    });
  }

  void _chooseHeader(){
    final value=int.tryParse(_headerController.text.trim());
    if(value==null||value<0||value>_rows.length){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('शीर्षक पंक्ति की सही संख्या लिखें।')));
      return;
    }
    setState((){
      _header=value-1;
      _mappings.remove(_sheet);
      _changed=true;
      _loadColumns();
    });
  }

  String _label(int c)=>_header>=0&&c<_rows[_header].length&&_rows[_header][c].trim().isNotEmpty
      ?_rows[_header][c]:'कॉलम ${c+1}';

  String _sample(int c){
    for(var r=_header+1;r<_rows.length&&r<_header+6;r++){
      if(c<_rows[r].length&&_rows[r][c].trim().isNotEmpty)return _rows[r][c];
    }
    return '';
  }

  Future<void> _apply() async {
    _saveCurrent();
    setState(()=>_busy=true);
    try{
      final next=await compute(_remapFile,(preview:widget.preview,mappings:Map<String,CaseImportMapping>.of(_mappings)));
      if(mounted)Navigator.pop(context,next);
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('कॉलम चयन लागू नहीं हुआ।')));
    }finally{
      if(mounted)setState(()=>_busy=false);
    }
  }

  @override
  void dispose(){_headerController.dispose();super.dispose();}

  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('कॉलम पहचान बदलें')),
    body:ListView.builder(
      itemCount:1+_width,
      itemBuilder:(context,i){
        if(i==0)return Padding(
          padding:const EdgeInsets.all(12),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('शीट और शीर्षक पंक्ति चुनें। हर कॉलम की सही जगह तय करें। बिना पहचानी जानकारी टिप्पणी में रहेगी।'),
            DropdownButton<String>(isExpanded:true,value:_sheet,
              items:[for(final name in _names)DropdownMenuItem(value:name,child:Text(name,overflow:TextOverflow.ellipsis))],
              onChanged:_busy?null:_changeSheet),
            Row(children:[
              Expanded(child:TextField(controller:_headerController,keyboardType:TextInputType.number,
                decoration:InputDecoration(labelText:'शीर्षक पंक्ति (0 = नहीं)',helperText:'0–${_rows.length}'))),
              TextButton(onPressed:_busy?null:_chooseHeader,child:const Text('लागू करें')),
            ]),
            TextButton(onPressed:_busy?null:()=>setState((){
              _mappings.remove(_sheet);_changed=false;_header=_initialHeader(_sheet);
              _headerController.text='${_header+1}';_loadColumns();
            }),child:const Text('स्वतः पहचान पर वापस')),
            if(_busy)const LinearProgressIndicator(),
          ]),
        );
        final c=i-1;
        return Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('${c+1}. ${_label(c)}',maxLines:3,overflow:TextOverflow.ellipsis),
            if(_sample(c).isNotEmpty)Text(_sample(c),maxLines:2,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.bodySmall),
            DropdownButton<String>(isExpanded:true,value:_columns[c]??_keep,
              items:[
                const DropdownMenuItem(value:_keep,child:Text('मूल विवरण टिप्पणी में रखें')),
                for(final e in CaseSpreadsheetImport.fieldLabels.entries)
                  DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis)),
              ],
              onChanged:_busy?null:(v)=>setState((){
                _changed=true;_columns[c]=v==_keep?null:v;
              })),
            const Divider(),
          ]));
      }),
    bottomNavigationBar:SafeArea(child:Padding(padding:const EdgeInsets.all(12),
      child:FilledButton(onPressed:_busy?null:_apply,child:const Text('नई पहचान से Preview बनाएँ')))),
  );
}
