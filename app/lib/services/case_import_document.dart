import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:path/path.dart' as p;

/// Only an explicit single-column vertical merge may supply context to a row.
class ImportCellMerge {
  const ImportCellMerge(this.firstRow, this.lastRow, this.column);
  final int firstRow, lastRow, column;
}

class CaseImportDocument {
  static const _maxRows = 10000;
  static const _maxColumns = 128;
  static const _maxExpanded = 48 * 1024 * 1024;

  // Check the central directory before inflating an OOXML package. Zip64,
  // encrypted files, spanning archives and oversized expansion are rejected.
  static Archive _archive(List<int> bytes) {
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    int u16(int pos) => data.getUint16(pos, Endian.little);
    int u32(int pos) => data.getUint32(pos, Endian.little);
    if (bytes.length < 22) throw const FormatException('अमान्य Office फ़ाइल।');
    var end = -1;
    for (var i = bytes.length - 22; i >= 0 && i >= bytes.length - 65557; i--) {
      if (u32(i) == 0x06054b50 && i + 22 + u16(i+20) == bytes.length) {
        end = i;
        break;
      }
    }
    if (end < 0 || u16(end+4) != 0 || u16(end+6) != 0 ||
        u16(end+8) != u16(end+10)) {
      throw const FormatException('अमान्य Office ZIP संरचना।');
    }
    final count = u16(end+10), size = u32(end+12), offset = u32(end+16);
    if (count == 65535 || count > 2048 || offset + size != end) {
      throw const FormatException('Office फ़ाइल की ZIP सीमा पार हुई।');
    }
    var cursor = offset, total = 0;
    for (var i=0;i<count;i++) {
      if (cursor+46>end || u32(cursor)!=0x02014b50 ||
          (u16(cursor+8)&1)!=0 || u16(cursor+34)!=0) {
        throw const FormatException('अमान्य या encrypted Office फ़ाइल।');
      }
      final compressed=u32(cursor+20), expanded=u32(cursor+24);
      final local=u32(cursor+42);
      if (compressed==0xffffffff || expanded==0xffffffff || local+30>offset ||
          u32(local)!=0x04034b50) {
        throw const FormatException('अमान्य Office ZIP entry।');
      }
      total+=expanded;
      if(total>_maxExpanded || expanded>_maxExpanded ||
          local+30+u16(local+26)+u16(local+28)+compressed>offset) {
        throw const FormatException('Office फ़ाइल में अत्यधिक डेटा है।');
      }
      cursor+=46+u16(cursor+28)+u16(cursor+30)+u16(cursor+32);
    }
    if(cursor!=end)throw const FormatException('अमान्य Office ZIP directory।');
    return ZipDecoder().decodeBytes(bytes);
  }

  static XmlDocument _xml(Archive archive, String name) {
    final matches=archive.files.where((f)=>f.isFile&&f.name==name).toList();
    if(matches.length!=1)throw const FormatException('Office table XML नहीं मिला।');
    final String value=utf8.decode(matches.single.content);
    if(value.length>_maxExpanded || value.contains('<!DOCTYPE') || value.contains('<!ENTITY')) {
      throw const FormatException('अमान्य Office XML।');
    }
    return XmlDocument.parse(value);
  }
  static Iterable<XmlElement> _children(XmlElement e,String name) =>
      e.childElements.where((n)=>n.name.local==name);
  static Iterable<XmlElement> _desc(XmlNode e,String name) =>
      e.descendants.whereType<XmlElement>().where((n)=>n.name.local==name);
  static String? _attr(XmlElement e,String name) {
    for(final a in e.attributes) {
      if(a.name.local==name)return a.value;
    }
    return null;
  }
  static int _column(String name) {
    var value=0;
    for(final c in name.codeUnits)value=value*26+c-64;
    return value-1;
  }

  static Map<String,List<ImportCellMerge>> xlsxMerges(List<int> bytes) {
    final archive=_archive(bytes);
    final book=_xml(archive,'xl/workbook.xml');
    final rels=_xml(archive,'xl/_rels/workbook.xml.rels');
    final targets=<String,String>{};
    for(final r in _desc(rels,'Relationship')){
      if(_attr(r,'TargetMode')=='External')continue;
      final id=_attr(r,'Id'),target=_attr(r,'Target');
      if(id==null||target==null)continue;
      final resolved=p.posix.normalize(target.startsWith('/')?target.substring(1):'xl/$target');
      if(resolved.startsWith('xl/worksheets/')&&resolved.endsWith('.xml'))targets[id]=resolved;
    }
    final result=<String,List<ImportCellMerge>>{};
    var totalRows=0,totalCells=0;
    for(final sheet in _desc(book,'sheet')){
      final name=_attr(sheet,'name'),target=targets[_attr(sheet,'id')];
      if(name==null||target==null)continue;
      final xml=_xml(archive,target);
      var maxRow=0;
      int boundedRef(String ref) {
        final match=RegExp(r'^([A-Z]{1,3})([1-9]\d{0,6})$').firstMatch(ref);
        if(match==null)throw const FormatException('Excel cell का पता अमान्य है।');
        final row=int.parse(match[2]!);
        final col=_column(match[1]!);
        if(row>_maxRows||col>=_maxColumns){
          throw const FormatException('Excel में अत्यधिक पंक्तियाँ या कॉलम हैं।');
        }
        return row;
      }
      // Inspect coordinates BEFORE the spreadsheet package can allocate a
      // dense grid from an attacker-controlled dimension or merge.
      for(final dimension in _desc(xml,'dimension')){
        final ref=_attr(dimension,'ref');
        if(ref!=null){
          for(final end in ref.split(':')){
            final row=boundedRef(end);
            if(row>maxRow)maxRow=row;
          }
        }
      }
      var physicalRows=0;
      for(final rowNode in _desc(xml,'row')){
        physicalRows++;
        final row=int.tryParse(_attr(rowNode,'r')??'$physicalRows')??0;
        if(row<=0||row>_maxRows||physicalRows>_maxRows)throw const FormatException('Excel row सीमा पार हुई।');
        if(row>maxRow)maxRow=row;
      }
      for(final cell in _desc(xml,'c')){
        if(++totalCells>_maxRows*_maxColumns)throw const FormatException('Excel cell सीमा पार हुई।');
        final ref=_attr(cell,'r');
        if(ref!=null){
          final row=boundedRef(ref);
          if(row>maxRow)maxRow=row;
        }
      }
      final merges=<ImportCellMerge>[];
      for(final m in _desc(xml,'mergeCell')){
        final ref=_attr(m,'ref')??'';
        final ends=ref.split(':');
        if(ends.length!=2)throw const FormatException('Excel merge अमान्य है।');
        for(final end in ends){
          final row=boundedRef(end);
          if(row>maxRow)maxRow=row;
        }
        final match=RegExp(r'^([A-Z]+)(\d+):([A-Z]+)(\d+)$').firstMatch(ref);
        if(match==null||match[1]!=match[3])continue;
        final c=_column(match[1]!);
        final a=int.parse(match[2]!)-1,b=int.parse(match[4]!)-1;
        if(a>=0&&b>a&&b<_maxRows&&c>=0&&c<_maxColumns)merges.add(ImportCellMerge(a,b,c));
      }
      totalRows+=maxRow;
      if(totalRows>_maxRows)throw const FormatException('Excel में कुल पंक्तियाँ अधिक हैं।');
      result[name]=merges;
    }
    return result;
  }

  /// Read the main document tables only; no macros, external relationships
  /// or embedded files. Preserve paragraph boundaries and explicit row spans.
  static ({Map<String,List<List<String>>> sheets, Map<String,List<ImportCellMerge>> merges})
      wordTables(List<int> bytes) {
    final archive=_archive(bytes);
    final xml=_xml(archive,'word/document.xml');
    final sheets=<String,List<List<String>>>{};
    final merges=<String,List<ImportCellMerge>>{};
    var totalRows=0, index=0;
    for(final table in _desc(xml,'tbl')){
      // Nested tables are not independent case lists.
      if(table.ancestors.whereType<XmlElement>().any((e)=>e.name.local=='tbl'))continue;
      final name='Word तालिका ${++index}';
      final rows=<List<String>>[];
      final spans=<ImportCellMerge>[];
      final active=<int,int>{};
      for(final row in _children(table,'tr')){
        if(++totalRows>_maxRows)throw const FormatException('Word में अत्यधिक पंक्तियाँ।');
        final cells=<String>[];
        final next=<int,int>{};
        for(final cell in _children(row,'tc')){
          final props=_children(cell,'tcPr').firstOrNull;
          final span=props==null?null:_children(props,'gridSpan').firstOrNull;
          final width=int.tryParse(span==null?'1':_attr(span,'val')??'1')??1;
          final vm=props==null?null:_children(props,'vMerge').firstOrNull;
          final c=cells.length;
          if(width<1||c+width>_maxColumns)throw const FormatException('Word में अत्यधिक कॉलम।');
          final paragraphs=_children(cell,'p');
          final value=paragraphs.map((q)=>_desc(q,'t').map((t)=>t.innerText).join()).join('\n');
          if(value.length>32000)throw const FormatException('Word cell बहुत बड़ा है।');
          if(vm!=null&&width==1){
            if(_attr(vm,'val')=='restart'){
              next[c]=rows.length;
            }else if(active.containsKey(c)){
              next[c]=active[c]!;
              spans.add(ImportCellMerge(active[c]!,rows.length,c));
            }
          }
          cells.add(value);
          for(var i=1;i<width;i++)cells.add('');
        }
        rows.add(cells);
        active..clear()..addAll(next);
      }
      if(rows.isNotEmpty){
        sheets[name]=rows;
        merges[name]=spans;
      }
    }
    if(sheets.isEmpty)throw const FormatException('Word में कोई तालिका नहीं मिली।');
    return (sheets:sheets,merges:merges);
  }

  static void fillMergedContext(List<List<String>> rows,List<ImportCellMerge> merges,
      {required int headerRow,required int endRow,required Set<int> columns}){
    for(final merge in merges){
      if(merge.firstRow<=headerRow||merge.lastRow>=endRow||merge.lastRow>=rows.length||
          !columns.contains(merge.column))continue;
      final source=rows[merge.firstRow];
      if(merge.column>=source.length||source[merge.column].trim().isEmpty)continue;
      final value=source[merge.column];
      for(var r=merge.firstRow+1;r<=merge.lastRow;r++){
        final row=rows[r];
        if(row.every((v)=>v.trim().isEmpty))continue;
        if(merge.column>=row.length){
          row.addAll(List.filled(merge.column-row.length+1,''));
        }
        if(row[merge.column].trim().isEmpty)row[merge.column]=value;
      }
    }
  }
}
