import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart' as excel;
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models/dak_record.dart';
import '../utils/constants.dart';
import '../utils/pdf_typography.dart';
import '../utils/register_csv_codec.dart';
import '../utils/secure_settings.dart';

enum DakExportFormat {
  pdf('PDF'),
  csv('CSV'),
  xlsx('Excel (.xlsx)');

  const DakExportFormat(this.label);
  final String label;
}

/// Only column keys are remembered; the selection never stores court data.
class DakExportPreferences {
  const DakExportPreferences(this.store);
  final SecureValueStore store;
  static const storageKey = 'dak_export_columns_v1';

  Future<List<String>> load({Iterable<String>? defaults}) async {
    final value = await store.read(storageKey);
    if (value == null)
      return List.of(defaults ?? DakExportService.defaultColumns);
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        final keys = decoded.whereType<String>().toSet();
        final known = DakExportService.columnLabels.keys
            .where(keys.contains)
            .toList();
        if (known.isNotEmpty) return known;
      }
    } on FormatException {
      // A stale preference must not prevent access to exports.
    }
    return List.of(defaults ?? DakExportService.defaultColumns);
  }

  Future<void> save(Iterable<String> columns) => store.write(
    storageKey,
    jsonEncode(DakExportService.selectedColumns(columns)),
  );
}

/// All three formats use the same explicit row/column projection. The PDF
/// never adds an unselected case number, name, date, note or other record field.
class DakExportService {
  // The row limit alone cannot bound memory: each original document may
  // contain 200,000 characters and encoders allocate additional copies.
  static const maxProjectedCharacters = 8 * 1024 * 1024;

  // New projection keys do not expand older saved name-only selections.
  // The raw storage fields and the mobile number remain separately selectable.
  static const identityRoles = <String, String>{
    'recipient_identity': 'recipient_name',
    'applicant_identity': 'applicant_name',
    'accused_identity': 'accused_name',
    'surety_identity': 'surety_name',
    'opponent_identity': 'opponent_name',
  };
  static const identityColumnLabels = <String, String>{
    'recipient_identity': 'साक्षी / प्राप्तकर्ता (नाम एवं पता)',
    'applicant_identity': 'आवेदक (नाम एवं पता)',
    'accused_identity': 'अभियुक्त (नाम एवं पता)',
    'surety_identity': 'जमानतदार (नाम एवं पता)',
    'opponent_identity': 'विपक्षीगण (नाम एवं पता)',
  };

  static const columnLabels = <String, String>{
    'serial_number': 'डाक क्रमांक',
    'received_date': 'प्राप्ति तिथि',
    'category': 'श्रेणी',
    'main_category': 'मुख्य श्रेणी',
    'letter_type': 'पत्र का प्रकार',
    'person_details': 'नाम एवं पता',
    ...identityColumnLabels,
    'status': 'स्थिति',
    'due_date': 'पेशी / नियत तिथि',
    'case_id': 'जुड़ा केस क्रमांक',
    ...DakRecord.fieldLabels,
    'notes': 'टिप्पणी',
    'information_text': 'सूचना',
    'source_text': 'मूल डाक का पाठ',
    'reminder_at_utc': 'रिमाइंडर समय (UTC)',
    'created_at_utc': 'बनाने का समय (UTC)',
    'updated_at_utc': 'बदलने का समय (UTC)',
    'id': 'डाक की आंतरिक पहचान',
  };

  static const defaultColumns = <String>[
    'serial_number',
    'received_date',
    'category',
    'due_date',
    'crime_no',
    'court_name',
    'person_details',
  ];

  // One role column may contain several numbered people in the same role.
  // Different roles (e.g. applicant and opponents) never share a default
  // column. The aggregate stays available as an explicit optional selection.
  static List<String> suggestedColumns(Iterable<DakRecord> records) {
    final roles = records.expand((record) => record.personIdentityKeys).toSet();
    if (roles.isEmpty) return List.of(defaultColumns);
    return [
      ...defaultColumns.where((key) => key != 'person_details'),
      for (final entry in identityRoles.entries)
        if (roles.contains(entry.value)) entry.key,
    ];
  }

  static List<String> selectedColumns(Iterable<String>? columns) {
    final result = (columns ?? columnLabels.keys).toSet().toList();
    if (result.isEmpty || result.any((key) => !columnLabels.containsKey(key))) {
      throw const FormatException(
        'रिपोर्ट में भेजने के लिए कम से कम एक सही कॉलम चुनें।',
      );
    }
    return List.unmodifiable(result);
  }

  static String value(DakRecord record, String key) => switch (key) {
    'serial_number' => record.serialNumber,
    'received_date' => record.receivedDate,
    'category' => record.letterTypeLabel,
    'main_category' => record.mainCategoryLabel,
    'letter_type' => record.letterTypeLabel,
    'person_details' => record.personDetails,
    _ when identityRoles.containsKey(key) =>
      record.personIdentityKeys.contains(identityRoles[key])
          ? record.personIdentity(identityRoles[key]!)
          : '',
    _ when identityRoles.containsValue(key) => record.personNamesOnly(key),
    'status' => record.status.label,
    'due_date' => record.effectiveDueDate,
    'case_id' => record.caseId?.toString() ?? '',
    'notes' => record.notes,
    'information_text' => record.informationText,
    'source_text' => record.sourceText,
    'reminder_at_utc' => record.reminderAtUtc?.toUtc().toIso8601String() ?? '',
    'created_at_utc' => record.createdAt,
    'updated_at_utc' => record.updatedAt,
    'id' => record.id?.toString() ?? '',
    _ => record.value(key),
  };

  /// Header followed by the exact raw values, shared with the on-screen preview.
  /// IDs are optional so existing one-off exports remain source-compatible.
  static List<List<String>> table(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) {
    final keys = selectedColumns(columns);
    final selected = recordIds == null
        ? records
        : records.where((record) => recordIds.contains(record.id)).toList();
    if (selected.isEmpty) {
      throw const FormatException('रिपोर्ट के लिए कम से कम एक डाक चुनें।');
    }
    if (selected.length > 5000) {
      throw const FormatException(
        'तिथि या श्रेणी का फिल्टर लगाकर 5,000 तक डाक चुनें।',
      );
    }
    final rows = <List<String>>[keys.map((key) => columnLabels[key]!).toList()];
    var characters = rows.single.fold<int>(0, (n, cell) => n + cell.length + 1);
    for (final record in selected) {
      final row = <String>[];
      for (final key in keys) {
        final cell = value(record, key);
        characters += cell.length + 1;
        if (characters > maxProjectedCharacters) {
          throw const FormatException(
            'रिपोर्ट का पाठ बहुत बड़ा है। कम डाक या कम कॉलम चुनकर अलग-अलग रिपोर्ट बनाएँ।',
          );
        }
        row.add(cell);
      }
      rows.add(row);
    }
    return rows;
  }

  static String spreadsheetCell(String value) => RegisterCsvCodec.spreadsheetValue(value);

  static String csv(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) {
    final rows = table(records, columns: columns, recordIds: recordIds);
    return '\uFEFF${const ListToCsvConverter().convert([for (final row in rows) row.map(spreadsheetCell).toList()])}';
  }

  /// Genuine OOXML workbook. Every value is explicitly a text cell so leading
  /// zeroes, case numbers, dates and formula-looking source text remain literal.
  static Uint8List xlsx(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) => _workbook(table(records, columns: columns, recordIds: recordIds));

  static Uint8List _workbook(List<List<String>> rows) {
    if (rows.any((row) => row.any((value) => value.length > 32767))) {
      throw const FormatException(
        'Excel के एक खाने में 32,767 अक्षर तक आ सकते हैं। पूरा लंबा पाठ भेजने के लिए CSV या PDF चुनें।',
      );
    }
    if (rows.any(
      (row) => row.any(
        (value) => RegExp(r'\r\n|\r|\n').allMatches(value).length > 253,
      ),
    )) {
      throw const FormatException(
        'Excel के एक खाने में 253 तक नई पंक्तियाँ आ सकती हैं। पूरा पाठ भेजने के लिए CSV या PDF चुनें।',
      );
    }
    final workbook = excel.Excel.createExcel();
    final initial = workbook.getDefaultSheet()!;
    workbook.rename(initial, 'डाक');
    workbook.setDefaultSheet('डाक');
    final sheet = workbook['डाक'];
    for (final row in rows) {
      sheet.appendRow(row.map((value) => excel.TextCellValue(value)).toList());
    }
    final bodyStyle = excel.CellStyle(
      textWrapping: excel.TextWrapping.WrapText,
      verticalAlign: excel.VerticalAlign.Top,
    );
    final headerStyle = bodyStyle.copyWith(boldVal: true);
    for (var column = 0; column < rows.first.length; column++) {
      sheet.setColumnWidth(column, 28);
      for (var row = 0; row < rows.length; row++) {
        sheet
            .cell(
              excel.CellIndex.indexByColumnRow(
                columnIndex: column,
                rowIndex: row,
              ),
            )
            .cellStyle = row == 0
            ? headerStyle
            : bodyStyle;
      }
    }
    final bytes = workbook.encode();
    if (bytes == null) throw StateError('Excel encoding failed');
    return Uint8List.fromList(bytes);
  }

  static Future<void> shareCsv(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) async {
    final bytes = Uint8List.fromList(
      utf8.encode(csv(records, columns: columns, recordIds: recordIds)),
    );
    await _shareBytes(bytes, 'csv', 'text/csv');
  }

  static Future<void> shareXlsx(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) async {
    final rows = table(records, columns: columns, recordIds: recordIds);
    final bytes = await compute(_workbook, rows);
    await _shareBytes(
      bytes,
      'xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  static Future<void> _shareBytes(
    Uint8List bytes,
    String extension,
    String mime,
  ) async {
    final name = 'dak_register_${AppConstants.todayYmd()}.$extension';
    await Share.shareXFiles(
      [XFile.fromData(bytes, mimeType: mime, name: name)],
      fileNameOverrides: [name],
      subject: 'डाक रजिस्टर',
    );
  }

  static Future<Uint8List> pdf(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) async {
    final keys = selectedColumns(columns);
    final data = table(records, columns: keys, recordIds: recordIds);
    final rows = data.skip(1).toList();
    final typography = await PdfTypography.load();
    try {
      final document = pw.Document();
      final landscape = keys.length > 4;
      // Tables cannot split an oversized row between pages. Use full-width,
      // page-spanning shaped paragraphs for many columns or long source text.
      final tabular =
          keys.length <= 6 &&
          rows.every(
            (row) => row.every(
              (text) => text.length <= 180 && '\n'.allMatches(text).length < 7,
            ),
          );
      document.addPage(
        pw.MultiPage(
          pageFormat: landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
          maxPages: 10000,
          margin: const pw.EdgeInsets.all(28),
          header: (_) => typography.text(
            'कोर्ट पैरवी — डाक रजिस्टर',
            fontSize: 16,
            bold: true,
          ),
          footer: (context) =>
              typography.text('पृष्ठ ${context.pageNumber}', fontSize: 9),
          build: (_) => [
            typography.text(
              'चुनी हुई डाक: ${rows.length}   चुने हुए कॉलम: ${keys.length}',
            ),
            pw.SizedBox(height: 12),
            if (tabular)
              typography.table(
                headers: data.first,
                rows: rows,
                fontSize: 10,
                headerFontSize: 10,
                columnFlex: keys
                    .map(
                      (key) => switch (key) {
                        'information_text' ||
                        'source_text' ||
                        'notes' ||
                        'address' ||
                        'opponent_address' ||
                        'person_details' => 2.0,
                        _ when identityRoles.containsKey(key) => 2.0,
                        'category' || 'parties' || 'subject' => 1.5,
                        _ => 1.0,
                      },
                    )
                    .toList(),
              )
            else
              for (var row = 0; row < rows.length; row++) ...[
                typography.text('डाक ${row + 1}', bold: true, fontSize: 12),
                for (var column = 0; column < keys.length; column++) ...[
                  typography.text(data.first[column], bold: true, fontSize: 10),
                  typography.text(rows[row][column], fontSize: 11),
                  pw.SizedBox(height: 5),
                ],
                pw.SizedBox(height: 6),
                pw.Divider(),
              ],
          ],
        ),
      );
      return await document.save();
    } finally {
      typography.dispose();
    }
  }

  static Future<void> sharePdf(
    List<DakRecord> records, {
    Iterable<String>? columns,
    Set<int>? recordIds,
  }) async {
    await Printing.sharePdf(
      bytes: await pdf(records, columns: columns, recordIds: recordIds),
      filename: 'dak_register_${AppConstants.todayYmd()}.pdf',
    );
  }

  static Future<void> share(
    List<DakRecord> records,
    List<String> columns,
    DakExportFormat format,
  ) => switch (format) {
    DakExportFormat.pdf => sharePdf(records, columns: columns),
    DakExportFormat.csv => shareCsv(records, columns: columns),
    DakExportFormat.xlsx => shareXlsx(records, columns: columns),
  };
}
