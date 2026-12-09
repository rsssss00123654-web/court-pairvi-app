import 'dart:convert';

/// A resumable, non-active case draft. Its payload stays inside the encrypted
/// SQLCipher database and is never materialized as a CaseModel until activation.
class CaseDraft {
  final int id;
  final String title;
  final String payloadJson;
  final String createdAtUtc;
  final String updatedAtUtc;

  const CaseDraft({
    required this.id,
    required this.title,
    required this.payloadJson,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  factory CaseDraft.fromMap(Map<String, Object?> map) => CaseDraft(
        id: (map['id'] as num).toInt(),
        title: (map['title'] ?? '').toString(),
        payloadJson: (map['payload_json'] ?? '').toString(),
        createdAtUtc: (map['created_at_utc'] ?? '').toString(),
        updatedAtUtc: (map['updated_at_utc'] ?? '').toString(),
      );

  Map<String, dynamic>? get payload {
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is! Map ||
          decoded['version'] != 1 ||
          decoded['fields'] is! Map) {
        return null;
      }
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }
}
