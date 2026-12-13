import 'dart:convert';

import 'package:court_pairvi_register/models/dak_record.dart';
import 'package:court_pairvi_register/screens/dak_export_screen.dart';
import 'package:court_pairvi_register/services/dak_export_service.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const records = [
    DakRecord(
      id: 1,
      receivedDate: '2026-12-13',
      category: DakCategory.witnessSummons,
      fields: {'court_name': 'सीजेएम 18', 'crime_no': '25/2025'},
      notes: 'गुप्त टिप्पणी',
    ),
    DakRecord(
      id: 2,
      receivedDate: '2026-12-13',
      category: DakCategory.other,
      fields: {'subject': 'दूसरी डाक', 'court_name': 'दूसरा न्यायालय'},
    ),
  ];

  testWidgets(
    'row selection and remembered columns match preview and actual export',
    (tester) async {
      final store = _MemoryStore(['crime_no', 'court_name']);
      List<DakRecord>? exported;
      List<String>? columns;
      DakExportFormat? format;
      await tester.pumpWidget(
        MaterialApp(
          home: DakExportScreen(
            records: records,
            preferenceStore: store,
            initialFormat: DakExportFormat.xlsx,
            exportAction: (rows, selected, selectedFormat) async {
              exported = rows;
              columns = selected;
              format = selectedFormat;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-export-row-1')));
      await tester.tap(find.text('पूर्वावलोकन'));
      await tester.pumpAndSettle();
      expect(find.text('गुप्त टिप्पणी'), findsNothing);
      expect(find.text('दूसरा न्यायालय'), findsNothing);
      expect(find.text('25/2025'), findsOneWidget);
      expect(find.text('सीजेएम 18'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dak-export-share')));
      await tester.pumpAndSettle();
      expect(exported!.map((record) => record.id), [1]);
      expect(columns, ['crime_no', 'court_name']);
      expect(format, DakExportFormat.xlsx);
      expect(jsonDecode(store.value!), ['crime_no', 'court_name']);
    },
  );

  testWidgets(
    'empty selections cannot export; failed export retains choices for retry',
    (tester) async {
      var attempts = 0;
      final exportedIds = <List<int?>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: DakExportScreen(
            records: records,
            preferenceStore: _MemoryStore(['court_name']),
            exportAction: (rows, columns, format) async {
              exportedIds.add(rows.map((row) => row.id).toList());
              if (++attempts == 1) throw StateError('test share failure');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-export-clear-rows')));
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('dak-export-share')),
      );
      expect(button.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('dak-export-row-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-export-share')));
      await tester.pumpAndSettle();
      expect(
        find.text('रिपोर्ट नहीं बनी। आपका चुनाव यहीं है; फिर प्रयास करें।'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dak-export-share')));
      await tester.pumpAndSettle();
      expect(exportedIds, [
        [1],
        [1],
      ]);
    },
  );
}

class _MemoryStore implements SecureValueStore {
  _MemoryStore(List<String> columns) : value = jsonEncode(columns);
  String? value;
  @override
  Future<String?> read(String key) async => value;
  @override
  Future<void> write(String key, String value) async => this.value = value;
}
