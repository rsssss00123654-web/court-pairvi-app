import 'dart:typed_data';

import '../database/gd_repository.dart';
import '../models/gd_report.dart';
import '../services/gd_export.dart';

/// A UI boundary for exercising save/review lifecycles with deterministic data.
/// Production routes use the same repository and export services as the app.
class GdUiActions {
  const GdUiActions({
    required this.list,
    required this.get,
    required this.sources,
    required this.saveDraft,
    required this.deleteDraft,
    required this.conflictsForReport,
    required this.changedSourceSerials,
    required this.markEntered,
    required this.voidEntered,
    required this.copyText,
    required this.pdf,
    required this.sharePdf,
    required this.printPdf,
  });

  final Future<List<GdReport>> Function({
    GdReportStatus? status,
    String? reportFrom,
    String? reportTo,
    required String query,
    required int limit,
    required int offset,
  })
  list;
  final Future<GdReport?> Function(int) get;
  final Future<List<GdSourceCandidate>> Function({
    required String receivedFrom,
    required String receivedTo,
    required GdSourceFilter filter,
    required String query,
    int? caseId,
    required int limit,
    required int offset,
  })
  sources;
  final Future<int> Function(GdReport) saveDraft;
  final Future<void> Function(int, {required String expectedUpdatedAt})
  deleteDraft;
  final Future<List<int>> Function(int) conflictsForReport;
  final Future<List<String>> Function(int) changedSourceSerials;
  final Future<void> Function(
    int, {
    required String expectedUpdatedAt,
    required String gdNumber,
    DateTime? enteredAtUtc,
    required List<int> acknowledgedConflictingReportIds,
  })
  markEntered;
  final Future<void> Function(
    int, {
    required String expectedUpdatedAt,
    required String reason,
  })
  voidEntered;
  final Future<void> Function(String) copyText;
  final Future<Uint8List> Function(String) pdf;
  final Future<void> Function(String) sharePdf;
  final Future<void> Function(String) printPdf;

  static final live = GdUiActions(
    list: GdRepository.instance.list,
    get: GdRepository.instance.get,
    sources: GdRepository.instance.sourceCandidates,
    saveDraft: GdRepository.instance.saveDraft,
    deleteDraft: GdRepository.instance.deleteDraft,
    conflictsForReport: GdRepository.instance.conflictsForReport,
    changedSourceSerials: GdRepository.instance.changedSourceSerials,
    markEntered: GdRepository.instance.markEntered,
    voidEntered: GdRepository.instance.voidEntered,
    copyText: GdExport.copyText,
    pdf: GdExport.pdf,
    sharePdf: GdExport.sharePdf,
    printPdf: GdExport.printPdf,
  );
}

String gdEnteredTime(DateTime time) {
  final ist = time.toUtc().add(const Duration(hours: 5, minutes: 30));
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(ist.day)}-${two(ist.month)}-${ist.year} '
      '${two(ist.hour)}:${two(ist.minute)} IST';
}
