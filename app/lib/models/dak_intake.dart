import 'dart:convert';

import '../services/dak_intake_service.dart';
import 'dak_record.dart';

/// Durable, reviewable work. A saved draft retains its record ID so retrying
/// after a process interruption cannot create the same letter a second time.
class DakIntakeDraft {
  const DakIntakeDraft({
    required this.id,
    required this.batchId,
    required this.candidate,
    required this.record,
    required this.sourcePages,
    this.reviewed = false,
    this.savedDakId,
    this.error = '',
    required this.updatedAt,
  });
  final int id, batchId;
  final DakIntakeCandidate candidate;
  final DakRecord record;

  /// Source row ID -> original page numbers, not request-global page numbers.
  final Map<int, List<int>> sourcePages;
  final bool reviewed;
  final int? savedDakId;
  final String error, updatedAt;
  bool get saved => savedDakId != null;

  /// Re-identification cannot replace a manually edited/reviewed proposal.
  bool get hasReviewWork {
    if (reviewed || saved || record.category != candidate.category ||
        record.caseId != null || record.notes.isNotEmpty ||
        record.status != DakStatus.received || record.reminderAtUtc != null ||
        record.sourceText != candidate.originalText ||
        record.informationText != (candidate.originalText.length <= DakRecord.maxInformationLength
          ? candidate.originalText : '')) return true;
    final initial = {
      for (final entry in candidate.fields.entries)
        if (candidate.category.fieldsForSubject(candidate.fields['subject'] ?? '').contains(entry.key) && entry.value.length <= DakRecord.fieldValueLimit(entry.key) &&
            (entry.key != 'next_date' || DakRecord.validDate(entry.value)))
          entry.key: entry.value,
    };
    if (record.effectiveDueDate != (initial['next_date'] ?? '')) return true;
    final keys = {...initial.keys, ...record.fields.keys};
    return keys.any((key) => (initial[key] ?? '').trim() != record.value(key).trim());
  }

  factory DakIntakeDraft.fromMap(Map<String, Object?> row) {
    final pages = jsonDecode(row['source_pages_json'] as String) as Map;
    return DakIntakeDraft(
      id: row['id'] as int,
      batchId: row['batch_id'] as int,
      candidate: DakIntakeCandidate.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(row['candidate_json'] as String) as Map,
        ),
      ),
      record: DakRecord.fromMap(
        Map<String, Object?>.from(
          jsonDecode(row['record_json'] as String) as Map,
        ),
      ),
      sourcePages: Map.unmodifiable({
        for (final entry in pages.entries)
          int.parse(entry.key as String): List<int>.unmodifiable(
            (entry.value as List).cast<int>(),
          ),
      }),
      reviewed: row['reviewed'] == 1,
      savedDakId: row['saved_dak_id'] as int?,
      error: row['error'] as String? ?? '',
      updatedAt: row['updated_at_utc'] as String,
    );
  }
}

class DakIntakeSource {
  const DakIntakeSource({
    required this.id,
    required this.batchId,
    required this.name,
    required this.filePath,
    required this.fileType,
    required this.vaultId,
    required this.mimeType,
    required this.originalPages,
    required this.fingerprint,
  });
  final int id, batchId;
  final String name, filePath, fileType, vaultId, mimeType, fingerprint;
  final List<int> originalPages;
  /// The retained PDF may contain only a subset of the original pages.
  /// Convert provenance numbers into 1-based positions in that retained PDF.
  List<int> localPagesFor(List<int> assigned) {
    if (assigned.isEmpty || assigned.any((page) => !originalPages.contains(page))) {
      return const [];
    }
    return [for (var i = 0; i < originalPages.length; i++)
      if (assigned.contains(originalPages[i])) i + 1];
  }

  factory DakIntakeSource.fromMap(Map<String, Object?> row) => DakIntakeSource(
    id: row['id'] as int,
    batchId: row['batch_id'] as int,
    name: row['file_name'] as String,
    filePath: row['file_path'] as String,
    fileType: row['file_type'] as String,
    vaultId: row['vault_id'] as String,
    mimeType: row['mime_type'] as String,
    originalPages: List<int>.unmodifiable(
      (jsonDecode(row['original_pages_json'] as String) as List).cast<int>(),
    ),
    fingerprint: row['fingerprint'] as String,
  );
}

class DakIntakeBatch {
  const DakIntakeBatch({
    required this.id,
    required this.text,
    required this.error,
    required this.drafts,
    required this.sources,
  });
  final int id;
  final String text, error;
  final List<DakIntakeDraft> drafts;
  final List<DakIntakeSource> sources;
  int get pendingCount => drafts.where((draft) => !draft.saved).length;
}
