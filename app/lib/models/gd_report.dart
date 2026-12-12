import 'dart:convert';

import 'dak_record.dart';

enum GdReportStatus {
  draft,
  entered,
  voided;

  String get label => switch (this) {
    draft => 'ड्राफ्ट',
    entered => 'GD में दर्ज चिह्नित',
    voided => 'दर्ज चिह्न निरस्त',
  };
}

enum GdSourceFilter {
  pending,
  entered,
  all;

  String get label => switch (this) {
    pending => 'GD में दर्ज नहीं',
    entered => 'GD में दर्ज चिह्नित',
    all => 'सभी डाक',
  };
}

class GdSourceCandidate {
  GdSourceCandidate({
    required this.record,
    Iterable<int> enteredReportIds = const [],
  }) : enteredReportIds = List.unmodifiable(enteredReportIds);
  final DakRecord record;
  final List<int> enteredReportIds;
  bool get isEntered => enteredReportIds.isNotEmpty;
}

class GdReportException implements Exception {
  GdReportException(
    this.code,
    this.message, {
    Iterable<int> conflictingReportIds = const [],
  }) : conflictingReportIds = List.unmodifiable(conflictingReportIds);
  final String code;
  final String message;
  final List<int> conflictingReportIds;
  @override
  String toString() => message;
}

/// A source snapshot survives edits and deletion of its live DAK record.
/// Only [dakId] may be unlinked; [sourceDakId] always retains the original ID.
class GdReportItem {
  const GdReportItem({
    this.id,
    this.reportId,
    this.dakId,
    required this.sourceDakId,
    required this.sourceSerial,
    required this.category,
    required this.informationText,
    required this.receivedDate,
    required this.sourceUpdatedAt,
    this.position = 0,
  });

  final int? id;
  final int? reportId;
  final int? dakId;
  final int sourceDakId;
  final String sourceSerial;
  final DakCategory category;
  final String informationText;
  final String receivedDate;
  final String sourceUpdatedAt;
  final int position;

  /// A blank canonical field may use the reviewed local field-based fallback;
  /// nonblank canonical information must match byte-for-byte, including space.
  bool matchesSource(DakRecord source) =>
      source.id == sourceDakId &&
      source.serialNumber == sourceSerial &&
      source.updatedAt == sourceUpdatedAt &&
      source.category == category &&
      source.receivedDate == receivedDate &&
      (source.informationText.trim().isEmpty ||
          source.informationText == informationText);

  factory GdReportItem.fromDak(
    DakRecord dak, {
    required String informationText,
    int position = 0,
  }) {
    if (dak.id == null) throw const FormatException('पहले डाक सुरक्षित करें।');
    return GdReportItem(
      dakId: dak.id,
      sourceDakId: dak.id!,
      sourceSerial: dak.serialNumber,
      category: dak.category,
      informationText: informationText,
      receivedDate: dak.receivedDate,
      sourceUpdatedAt: dak.updatedAt,
      position: position,
    );
  }

  GdReportItem copyWith({
    int? id,
    int? reportId,
    int? dakId,
    bool clearIdentity = false,
    bool clearDakLink = false,
    String? informationText,
    int? position,
  }) => GdReportItem(
    id: clearIdentity ? null : id ?? this.id,
    reportId: clearIdentity ? null : reportId ?? this.reportId,
    dakId: clearDakLink ? null : dakId ?? this.dakId,
    sourceDakId: sourceDakId,
    sourceSerial: sourceSerial,
    category: category,
    informationText: informationText ?? this.informationText,
    receivedDate: receivedDate,
    sourceUpdatedAt: sourceUpdatedAt,
    position: position ?? this.position,
  );

  void validate({bool persisted = false}) {
    if ((persisted && (id == null || reportId == null)) ||
        (id != null && id! <= 0) ||
        (reportId != null && reportId! <= 0) ||
        sourceDakId <= 0 ||
        (dakId != null && dakId != sourceDakId) ||
        !RegExp(r'^DAK/(19\d{2}|20\d{2}|2100)/\d{6,}$')
            .hasMatch(sourceSerial) ||
        sourceSerial.length > 80 ||
        (int.tryParse(sourceSerial.split('/').last) ?? 0) <= 0 ||
        !DakRecord.validDate(receivedDate) ||
        !GdReport.validUtcTimestamp(sourceUpdatedAt) ||
        informationText.trim().isEmpty ||
        informationText.length > DakRecord.maxInformationLength ||
        position < 0 ||
        position >= GdReport.maxItems) {
      throw const FormatException('GD की डाक सूचना या स्रोत पहचान अमान्य है।');
    }
  }

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    if (reportId != null) 'report_id': reportId,
    'dak_id': dakId,
    'source_dak_id': sourceDakId,
    'source_serial': sourceSerial,
    'category': category.name,
    'information_text': informationText,
    'received_date': receivedDate,
    'source_updated_at_utc': sourceUpdatedAt,
    'position': position,
  };

  factory GdReportItem.fromMap(Map<String, Object?> row) {
    try {
      final item = GdReportItem(
        id: row['id'] as int?,
        reportId: row['report_id'] as int?,
        dakId: row['dak_id'] as int?,
        sourceDakId: row['source_dak_id'] as int,
        sourceSerial: row['source_serial'] as String,
        category: DakCategory.values.byName(row['category'] as String),
        informationText: row['information_text'] as String,
        receivedDate: row['received_date'] as String,
        sourceUpdatedAt: row['source_updated_at_utc'] as String,
        position: row['position'] as int,
      );
      item.validate(persisted: true);
      return item;
    } catch (_) {
      throw const FormatException('GD स्रोत snapshot अमान्य है।');
    }
  }
}

/// Entered/voided text and source snapshots are immutable. Exporting a draft
/// never changes this status; marking it is an explicit local operator action.
class GdReport {
  const GdReport({
    this.id,
    required this.reportDate,
    required this.rangeFrom,
    required this.rangeTo,
    this.status = GdReportStatus.draft,
    this.bodyText = '',
    this.items = const [],
    this.gdNumber = '',
    this.enteredAtUtc,
    this.markedAtUtc = '',
    this.voidReason = '',
    this.voidedAtUtc = '',
    this.acknowledgedConflictingReportIds = const [],
    this.revision = 0,
    this.createdAt = '',
    this.updatedAt = '',
  });

  static const maxItems = 100;
  static const maxBodyLength = 200000;
  static const maxAcknowledgedConflicts = 1000;
  final int? id;
  final String reportDate;
  final String rangeFrom;
  final String rangeTo;
  final GdReportStatus status;
  final String bodyText;
  final List<GdReportItem> items;
  final String gdNumber;

  /// Optional manually supplied GD entry time, not the app's marking time.
  final DateTime? enteredAtUtc;
  final String markedAtUtc;
  final String voidReason;
  final String voidedAtUtc;
  final List<int> acknowledgedConflictingReportIds;
  final int revision;
  final String createdAt;
  final String updatedAt;

  GdReport copyWith({
    int? id,
    String? reportDate,
    String? rangeFrom,
    String? rangeTo,
    GdReportStatus? status,
    String? bodyText,
    List<GdReportItem>? items,
    String? gdNumber,
    DateTime? enteredAtUtc,
    bool clearEnteredAt = false,
    String? markedAtUtc,
    String? voidReason,
    String? voidedAtUtc,
    List<int>? acknowledgedConflictingReportIds,
    int? revision,
    String? createdAt,
    String? updatedAt,
  }) => GdReport(
    id: id ?? this.id,
    reportDate: reportDate ?? this.reportDate,
    rangeFrom: rangeFrom ?? this.rangeFrom,
    rangeTo: rangeTo ?? this.rangeTo,
    status: status ?? this.status,
    bodyText: bodyText ?? this.bodyText,
    items: List.unmodifiable(items ?? this.items),
    gdNumber: gdNumber ?? this.gdNumber,
    enteredAtUtc: clearEnteredAt ? null : enteredAtUtc ?? this.enteredAtUtc,
    markedAtUtc: markedAtUtc ?? this.markedAtUtc,
    voidReason: voidReason ?? this.voidReason,
    voidedAtUtc: voidedAtUtc ?? this.voidedAtUtc,
    acknowledgedConflictingReportIds: List.unmodifiable(
      acknowledgedConflictingReportIds ?? this.acknowledgedConflictingReportIds,
    ),
    revision: revision ?? this.revision,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  GdReport copyAsDraft({String? reportDate}) => GdReport(
    reportDate: reportDate ?? this.reportDate,
    rangeFrom: rangeFrom,
    rangeTo: rangeTo,
    bodyText: bodyText,
    items: List.unmodifiable(
      items.map((item) => item.copyWith(clearIdentity: true)),
    ),
  );

  static bool validUtcTimestamp(String value) {
    final parsed = DateTime.tryParse(value);
    return value.length >= 20 &&
        DakRecord.validDate(value.substring(0, 10)) &&
        parsed != null &&
        parsed.isUtc;
  }

  void validate({bool persisted = false}) {
    if ((id != null && id! <= 0) ||
        (persisted && (id == null || revision < 1)) ||
        revision < 0 ||
        !DakRecord.validDate(reportDate) ||
        !DakRecord.validDate(rangeFrom) ||
        !DakRecord.validDate(rangeTo) ||
        rangeFrom.compareTo(rangeTo) > 0 ||
        bodyText.length > maxBodyLength ||
        items.length > maxItems ||
        gdNumber.length > 100 ||
        voidReason.length > 2000 ||
        (enteredAtUtc != null &&
            (enteredAtUtc!.year < 1900 || enteredAtUtc!.year > 2100)) ||
        (persisted &&
            (!validUtcTimestamp(createdAt) || !validUtcTimestamp(updatedAt)))) {
      throw const FormatException(
        'GD रिपोर्ट की पहचान, तारीख या पाठ अमान्य है।',
      );
    }
    final sourceIds = <int>{};
    final serials = <String>{};
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      item.validate(persisted: persisted);
      if (item.position != index ||
          !sourceIds.add(item.sourceDakId) ||
          !serials.add(item.sourceSerial) ||
          (persisted && item.reportId != id) ||
          item.receivedDate.compareTo(rangeFrom) < 0 ||
          item.receivedDate.compareTo(rangeTo) > 0) {
        throw const FormatException(
          'GD में स्रोत, क्रम या तारीख सीमा अमान्य है।',
        );
      }
    }
    final acknowledgements = acknowledgedConflictingReportIds.toSet();
    if (acknowledgements.length != acknowledgedConflictingReportIds.length ||
        acknowledgements.length > maxAcknowledgedConflicts ||
        acknowledgements.any((value) => value <= 0 || value == id)) {
      throw const FormatException('GD की दोहराव पुष्टि अमान्य है।');
    }
    if (status == GdReportStatus.draft) {
      if (gdNumber.isNotEmpty ||
          enteredAtUtc != null ||
          markedAtUtc.isNotEmpty ||
          voidReason.isNotEmpty ||
          voidedAtUtc.isNotEmpty ||
          acknowledgements.isNotEmpty) {
        throw const FormatException(
          'ड्राफ्ट को GD में दर्ज चिह्नित नहीं किया गया है।',
        );
      }
    } else {
      if (bodyText.trim().isEmpty ||
          items.isEmpty ||
          !validUtcTimestamp(markedAtUtc)) {
        throw const FormatException(
          'दर्ज GD का पाठ, स्रोत या चिह्नित समय अमान्य है।',
        );
      }
      if (status == GdReportStatus.entered &&
          (voidReason.isNotEmpty || voidedAtUtc.isNotEmpty)) {
        throw const FormatException('दर्ज GD में निरस्तीकरण विवरण अमान्य है।');
      }
      if (status == GdReportStatus.voided &&
          (voidReason.trim().isEmpty || !validUtcTimestamp(voidedAtUtc))) {
        throw const FormatException(
          'GD चिह्न निरस्त करने का कारण और समय आवश्यक है।',
        );
      }
    }
  }

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'report_date': reportDate,
    'range_from': rangeFrom,
    'range_to': rangeTo,
    'status': status.name,
    'body_text': bodyText,
    'gd_number': gdNumber,
    'entered_at_utc': enteredAtUtc?.toUtc().toIso8601String(),
    'marked_at_utc': markedAtUtc,
    'void_reason': voidReason,
    'voided_at_utc': voidedAtUtc,
    'acknowledged_conflicts_json': jsonEncode(acknowledgedConflictingReportIds),
    'revision': revision,
    'created_at_utc': createdAt,
    'updated_at_utc': updatedAt,
  };

  factory GdReport.fromMap(
    Map<String, Object?> row, {
    List<GdReportItem> items = const [],
  }) {
    try {
      final rawAcknowledgements = row['acknowledged_conflicts_json'];
      if (rawAcknowledgements is! String ||
          rawAcknowledgements.length > 24000) {
        throw const FormatException('GD दोहराव डेटा अमान्य है।');
      }
      final acknowledgements = jsonDecode(rawAcknowledgements);
      if (acknowledgements is! List ||
          acknowledgements.any((id) => id is! int)) {
        throw const FormatException('GD दोहराव डेटा अमान्य है।');
      }
      final entered = row['entered_at_utc'];
      if (entered != null &&
          (entered is! String || !validUtcTimestamp(entered))) {
        throw const FormatException('GD समय अमान्य है।');
      }
      final report = GdReport(
        id: row['id'] as int,
        reportDate: row['report_date'] as String,
        rangeFrom: row['range_from'] as String,
        rangeTo: row['range_to'] as String,
        status: GdReportStatus.values.byName(row['status'] as String),
        bodyText: row['body_text'] as String,
        items: List.unmodifiable(items),
        gdNumber: row['gd_number'] as String,
        enteredAtUtc: entered == null
            ? null
            : DateTime.parse(entered as String),
        markedAtUtc: row['marked_at_utc'] as String,
        voidReason: row['void_reason'] as String,
        voidedAtUtc: row['voided_at_utc'] as String,
        acknowledgedConflictingReportIds: List.unmodifiable(
          acknowledgements.cast<int>(),
        ),
        revision: row['revision'] as int,
        createdAt: row['created_at_utc'] as String,
        updatedAt: row['updated_at_utc'] as String,
      );
      report.validate(persisted: true);
      return report;
    } catch (_) {
      throw const FormatException('GD रिपोर्ट का सुरक्षित डेटा अमान्य है।');
    }
  }
}
