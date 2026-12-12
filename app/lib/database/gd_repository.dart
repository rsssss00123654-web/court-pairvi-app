import 'package:sqflite_sqlcipher/sqflite.dart';

import '../models/dak_record.dart';
import '../models/gd_report.dart';
import '../services/audit_trail_service.dart';
import 'dak_repository.dart';
import 'database_helper.dart';

/// Local GD preparation/history shares the encrypted register and audit chain.
/// Finalization is explicit; printing/exporting has no persistence side effect.
class GdRepository {
  GdRepository._();
  static final instance = GdRepository._();
  static const tableReports = 'gd_reports';
  static const tableItems = 'gd_report_items';

  static const createReportsSql = '''
    CREATE TABLE IF NOT EXISTS gd_reports (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      report_date TEXT NOT NULL,
      range_from TEXT NOT NULL,
      range_to TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('draft','entered','voided')),
      body_text TEXT NOT NULL DEFAULT '',
      gd_number TEXT NOT NULL DEFAULT '',
      entered_at_utc TEXT,
      marked_at_utc TEXT NOT NULL DEFAULT '',
      void_reason TEXT NOT NULL DEFAULT '',
      voided_at_utc TEXT NOT NULL DEFAULT '',
      acknowledged_conflicts_json TEXT NOT NULL DEFAULT '[]',
      revision INTEGER NOT NULL CHECK(revision > 0),
      created_at_utc TEXT NOT NULL,
      updated_at_utc TEXT NOT NULL,
      CHECK(range_from <= range_to),
      CHECK(length(body_text) <= 200000),
      CHECK(length(gd_number) <= 100),
      CHECK(length(void_reason) <= 2000),
      CHECK((status = 'draft' AND gd_number = '' AND entered_at_utc IS NULL
          AND marked_at_utc = '' AND void_reason = '' AND voided_at_utc = ''
          AND acknowledged_conflicts_json = '[]')
        OR (status = 'entered' AND marked_at_utc <> ''
          AND void_reason = '' AND voided_at_utc = '')
        OR (status = 'voided' AND marked_at_utc <> ''
          AND length(trim(void_reason)) > 0 AND voided_at_utc <> ''))
    )
  ''';
  static const createItemsSql = '''
    CREATE TABLE IF NOT EXISTS gd_report_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      report_id INTEGER NOT NULL,
      dak_id INTEGER,
      source_dak_id INTEGER NOT NULL CHECK(source_dak_id > 0),
      source_serial TEXT NOT NULL,
      category TEXT NOT NULL CHECK(category IN ('surrenderApplication','surrenderNotice','highCourt','mediation','suretyVerification','witnessSummons','anticipatoryBail','application1734','vehicleRelease','other')),
      information_text TEXT NOT NULL CHECK(length(information_text) BETWEEN 1 AND 20000),
      received_date TEXT NOT NULL,
      source_updated_at_utc TEXT NOT NULL,
      position INTEGER NOT NULL CHECK(position BETWEEN 0 AND 99),
      CHECK(dak_id IS NULL OR dak_id = source_dak_id),
      UNIQUE(report_id, position),
      UNIQUE(report_id, source_dak_id),
      UNIQUE(report_id, source_serial),
      FOREIGN KEY(report_id) REFERENCES gd_reports(id) ON DELETE CASCADE,
      FOREIGN KEY(dak_id) REFERENCES dak_records(id) ON DELETE SET NULL
    )
  ''';
  static const enteredSourceConflictsSql = '''
    SELECT DISTINCT other.report_id FROM gd_report_items selected
    JOIN gd_report_items other
      ON other.source_dak_id = selected.source_dak_id
        OR other.source_serial = selected.source_serial
    JOIN gd_reports report ON report.id = other.report_id
    WHERE selected.report_id = ? AND other.report_id != ?
      AND report.status = 'entered'
    ORDER BY other.report_id
  ''';
  static const markEnteredSql = '''
    UPDATE gd_reports SET status = 'entered', gd_number = ?, entered_at_utc = ?,
      marked_at_utc = ?, acknowledged_conflicts_json = ?,
      revision = revision + 1, updated_at_utc = ?
    WHERE id = ? AND status = 'draft' AND revision = ? AND updated_at_utc = ?
  ''';
  static const voidEnteredSql = '''
    UPDATE gd_reports SET status = 'voided', void_reason = ?, voided_at_utc = ?,
      revision = revision + 1, updated_at_utc = ?
    WHERE id = ? AND status = 'entered' AND revision = ? AND updated_at_utc = ?
  ''';

  static Future<void> createSchema(DatabaseExecutor db) async {
    await db.execute(createReportsSql);
    await db.execute(createItemsSql);
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_gd_reports_date ON gd_reports(report_date,id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_gd_items_source ON gd_report_items(source_dak_id,report_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_gd_items_serial ON gd_report_items(source_serial,report_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_gd_items_live_dak ON gd_report_items(dak_id)',
    );
  }

  static String _nextTime([String previous = '']) {
    var now = DateTime.now().toUtc();
    final old = DateTime.tryParse(previous);
    if (old != null && !now.isAfter(old))
      now = old.add(const Duration(microseconds: 1));
    return now.toIso8601String();
  }

  Future<GdReport?> _get(DatabaseExecutor db, int id) async {
    final rows = await db.query(
      tableReports,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final items = await db.query(
      tableItems,
      where: 'report_id = ?',
      whereArgs: [id],
      orderBy: 'position ASC',
    );
    return GdReport.fromMap(
      rows.single,
      items: items.map(GdReportItem.fromMap).toList(),
    );
  }

  Future<GdReport?> get(int id) async =>
      (await DatabaseHelper.instance.database).transaction(
        (txn) => _get(txn, id),
      );

  Future<List<GdReport>> list({
    GdReportStatus? status,
    String? reportFrom,
    String? reportTo,
    String query = '',
    int limit = 50,
    int offset = 0,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (status != null) {
      where.add('r.status = ?');
      args.add(status.name);
    }
    if (reportFrom != null) {
      where.add('r.report_date >= ?');
      args.add(reportFrom);
    }
    if (reportTo != null) {
      where.add('r.report_date <= ?');
      args.add(reportTo);
    }
    if (query.trim().isNotEmpty) {
      where.add(
        "(instr(lower(r.body_text || ' ' || r.gd_number),lower(?)) > 0 OR EXISTS (SELECT 1 FROM gd_report_items i WHERE i.report_id = r.id AND instr(lower(i.source_serial),lower(?)) > 0))",
      );
      args.addAll([query.trim(), query.trim()]);
    }
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT r.* FROM gd_reports r ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY r.report_date DESC,r.id DESC LIMIT ? OFFSET ?',
        [...args, limit.clamp(1, 200), offset < 0 ? 0 : offset],
      );
      if (rows.isEmpty) return <GdReport>[];
      final ids = rows.map((row) => row['id'] as int).toList();
      final snapshots = await txn.query(
        tableItems,
        where: 'report_id IN (${List.filled(ids.length, '?').join(',')})',
        whereArgs: ids,
        orderBy: 'report_id,position',
      );
      final byReport = <int, List<GdReportItem>>{};
      for (final row in snapshots) {
        final item = GdReportItem.fromMap(row);
        byReport.putIfAbsent(item.reportId!, () => []).add(item);
      }
      return rows
          .map((row) => GdReport.fromMap(row, items: byReport[row['id']] ?? []))
          .toList();
    });
  }

  Future<List<GdSourceCandidate>> sourceCandidates({
    required String receivedFrom,
    required String receivedTo,
    GdSourceFilter filter = GdSourceFilter.pending,
    String query = '',
    int? caseId,
    int limit = 50,
    int offset = 0,
  }) async {
    if (!DakRecord.validDate(receivedFrom) ||
        !DakRecord.validDate(receivedTo) ||
        receivedFrom.compareTo(receivedTo) > 0) {
      throw const FormatException('डाक प्राप्ति की तारीख सीमा अमान्य है।');
    }
    const entered =
        "EXISTS (SELECT 1 FROM gd_report_items i JOIN gd_reports r ON r.id = i.report_id WHERE r.status = 'entered' AND (i.source_dak_id = d.id OR i.source_serial = d.serial_number))";
    final where = <String>['d.received_date >= ?', 'd.received_date <= ?'];
    final args = <Object?>[receivedFrom, receivedTo];
    if (filter == GdSourceFilter.pending) where.add('NOT $entered');
    if (filter == GdSourceFilter.entered) where.add(entered);
    if (caseId != null) {
      where.add('d.case_id = ?');
      args.add(caseId);
    }
    if (query.trim().isNotEmpty) {
      where.add(
        "instr(lower(d.serial_number || ' ' || d.fields_json || ' ' || d.information_text || ' ' || d.notes),lower(?)) > 0",
      );
      args.add(query.trim());
    }
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT d.* FROM dak_records d WHERE ${where.join(' AND ')} ORDER BY d.received_date,d.id LIMIT ? OFFSET ?',
        [...args, limit.clamp(1, 200), offset < 0 ? 0 : offset],
      );
      if (rows.isEmpty) return <GdSourceCandidate>[];
      final ids = rows.map((row) => row['id'] as int).toList();
      final links = await _enteredLinks(txn, ids);
      return rows
          .map(
            (row) => GdSourceCandidate(
              record: DakRecord.fromMap(row),
              enteredReportIds: links[row['id']] ?? [],
            ),
          )
          .toList();
    });
  }

  Future<Map<int, List<int>>> _enteredLinks(
    DatabaseExecutor db,
    List<int> ids, {
    int? excludingReportId,
  }) async {
    if (ids.isEmpty) return {};
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT d.id AS dak_id, i.report_id FROM dak_records d
      JOIN gd_report_items i ON i.source_dak_id = d.id OR i.source_serial = d.serial_number
      JOIN gd_reports r ON r.id = i.report_id
      WHERE r.status = 'entered' AND d.id IN (${List.filled(ids.length, '?').join(',')})
        AND r.id != ? ORDER BY d.id,i.report_id
    ''',
      [...ids, excludingReportId ?? 0],
    );
    final result = <int, List<int>>{};
    for (final row in rows) {
      result
          .putIfAbsent(row['dak_id'] as int, () => [])
          .add(row['report_id'] as int);
    }
    return result;
  }

  Future<List<int>> conflictsForDakIds(
    List<int> ids, {
    int? excludingReportId,
  }) async {
    if (ids.length > GdReport.maxItems)
      throw ArgumentError('एक GD में अधिकतम 100 डाक चुनें।');
    final links = await _enteredLinks(
      await DatabaseHelper.instance.database,
      ids,
      excludingReportId: excludingReportId,
    );
    return links.values.expand((value) => value).toSet().toList()..sort();
  }

  Future<List<int>> _conflicts(DatabaseExecutor db, int reportId) async =>
      (await db.rawQuery(enteredSourceConflictsSql, [
        reportId,
        reportId,
      ])).map((row) => row['report_id'] as int).toList();

  Future<List<int>> conflictsForReport(int reportId) async =>
      _conflicts(await DatabaseHelper.instance.database, reportId);

  /// A saved snapshot remains authoritative for this draft. Surface later
  /// source edits/deletions for operator review without rewriting that text.
  Future<List<String>> changedSourceSerials(int reportId) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      '''
      SELECT item.source_serial FROM gd_report_items item
      LEFT JOIN dak_records source ON source.id = item.dak_id
      WHERE item.report_id = ? AND (source.id IS NULL
        OR source.serial_number != item.source_serial
        OR source.updated_at_utc != item.source_updated_at_utc)
      ORDER BY item.position
    ''',
      [reportId],
    );
    return rows.map((row) => row['source_serial'] as String).toList();
  }

  Future<GdReportItem> _verifySnapshot(
    DatabaseExecutor txn,
    GdReportItem item,
  ) async {
    final rows = await txn.query(
      DakRepository.tableRecords,
      where: 'id = ? AND serial_number = ?',
      whereArgs: [item.sourceDakId, item.sourceSerial],
      limit: 1,
    );
    final live = rows.isEmpty ? null : DakRecord.fromMap(rows.single);
    final history = await txn.query(
      tableItems,
      columns: ['id'],
      where: 'source_dak_id = ? AND source_serial = ? AND category = ? AND information_text = ? AND received_date = ? AND source_updated_at_utc = ?',
      whereArgs: [
        item.sourceDakId,
        item.sourceSerial,
        item.category.name,
        item.informationText,
        item.receivedDate,
        item.sourceUpdatedAt,
      ],
      limit: 1,
    );
    if (history.isEmpty) {
      if (live == null) {
        throw GdReportException(
          'source_missing',
          'चुनी गई डाक अब उपलब्ध नहीं है। सूची दोबारा खोलें।',
        );
      }
      if (!item.matchesSource(live)) {
        throw GdReportException(
          'source_changed',
          'चुनी गई डाक की सूचना बदल चुकी है। स्रोत जाँचकर दोबारा चुनें।',
        );
      }
    }
    return item.copyWith(
      clearIdentity: true,
      dakId: live?.id,
      clearDakLink: live == null,
    );
  }

  Future<int> saveDraft(GdReport draft) async {
    draft = draft.copyWith(
      items: [
        for (var index = 0; index < draft.items.length; index++)
          draft.items[index].copyWith(position: index),
      ],
    );
    draft.validate();
    if (draft.status != GdReportStatus.draft) {
      throw GdReportException(
        'not_draft',
        'दर्ज GD का पाठ बदल नहीं सकता। सुधार के लिए नया ड्राफ्ट बनाएँ।',
      );
    }
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final previous = draft.id == null ? null : await _get(txn, draft.id!);
      if (draft.id != null) {
        _checkVersion(
          previous,
          draft.updatedAt,
          expectedRevision: draft.revision,
        );
        if (previous!.status != GdReportStatus.draft) {
          throw GdReportException('not_draft', 'यह GD अब ड्राफ्ट नहीं है।');
        }
      }
      final items = <GdReportItem>[];
      for (final item in draft.items)
        items.add(await _verifySnapshot(txn, item));
      final now = _nextTime(previous?.updatedAt ?? '');
      final saved = draft.copyWith(
        createdAt: previous?.createdAt ?? now,
        updatedAt: now,
        revision: (previous?.revision ?? 0) + 1,
      );
      final row = saved.toMap()..remove('id');
      final int id;
      if (previous == null) {
        id = await txn.insert(
          tableReports,
          row,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      } else {
        id = previous.id!;
        final changed = await txn.update(
          tableReports,
          row,
          where: 'id = ? AND status = ? AND revision = ?',
          whereArgs: [id, 'draft', previous.revision],
        );
        if (changed != 1)
          throw GdReportException(
            'stale_report',
            'GD बदल चुकी है। दोबारा खोलें।',
          );
        await txn.delete(tableItems, where: 'report_id = ?', whereArgs: [id]);
      }
      for (final item in items) {
        await txn.insert(
          tableItems,
          item.copyWith(reportId: id).toMap(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
      await AuditTrailService.append(
        txn,
        eventType: previous == null ? 'gd.draft_created' : 'gd.draft_updated',
        entityType: 'gd_report',
        entityId: '$id',
        details: {'source_count': items.length},
      );
      return id;
    });
  }

  void _checkVersion(
    GdReport? report,
    String expectedUpdatedAt, {
    int? expectedRevision,
  }) {
    if (report == null)
      throw GdReportException('not_found', 'GD रिपोर्ट उपलब्ध नहीं है।');
    if (expectedUpdatedAt.isEmpty ||
        report.updatedAt != expectedUpdatedAt ||
        (expectedRevision != null && expectedRevision != report.revision)) {
      throw GdReportException(
        'stale_report',
        'GD रिपोर्ट में दूसरे बदलाव हो चुके हैं। दोबारा खोलकर जाँचें।',
      );
    }
  }

  Future<void> markEntered(
    int id, {
    required String expectedUpdatedAt,
    int? expectedRevision,
    String gdNumber = '',
    DateTime? enteredAtUtc,
    List<int> acknowledgedConflictingReportIds = const [],
  }) async {
    final acknowledged = List<int>.of(acknowledgedConflictingReportIds)..sort();
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final report = await _get(txn, id);
      _checkVersion(
        report,
        expectedUpdatedAt,
        expectedRevision: expectedRevision,
      );
      if (report!.status != GdReportStatus.draft) {
        throw GdReportException(
          'not_draft',
          'यह GD पहले ही दर्ज चिह्नित या निरस्त हो चुकी है।',
        );
      }
      final conflicts = await _conflicts(txn, id);
      if (conflicts.length != acknowledged.length ||
          List.generate(
            conflicts.length,
            (i) => conflicts[i] == acknowledged[i],
          ).contains(false)) {
        throw GdReportException(
          'duplicate_sources',
          'इन डाक स्रोतों की दूसरी GD पहले से दर्ज चिह्नित है। संबंधित रिपोर्ट जाँचकर दोहराव की पुष्टि करें।',
          conflictingReportIds: conflicts,
        );
      }
      final now = _nextTime(report.updatedAt);
      final entered = report.copyWith(
        status: GdReportStatus.entered,
        gdNumber: gdNumber.trim(),
        enteredAtUtc: enteredAtUtc?.toUtc(),
        markedAtUtc: now,
        updatedAt: now,
        revision: report.revision + 1,
        acknowledgedConflictingReportIds: conflicts,
      );
      entered.validate(persisted: true);
      final row = entered.toMap();
      final changed = await txn.rawUpdate(markEnteredSql, [
        row['gd_number'],
        row['entered_at_utc'],
        now,
        row['acknowledged_conflicts_json'],
        now,
        id,
        report.revision,
        expectedUpdatedAt,
      ]);
      if (changed != 1)
        throw GdReportException(
          'stale_report',
          'GD दर्ज चिह्नित नहीं हुई। दोबारा जाँचें।',
        );
      await AuditTrailService.append(
        txn,
        eventType: 'gd.entered',
        entityType: 'gd_report',
        entityId: '$id',
        details: {
          'source_count': report.items.length,
          'duplicate_report_ids': conflicts,
          'gd_number_supplied': entered.gdNumber.isNotEmpty,
          'entry_time_supplied': enteredAtUtc != null,
        },
      );
    });
  }

  Future<void> voidEntered(
    int id, {
    required String expectedUpdatedAt,
    int? expectedRevision,
    required String reason,
  }) async {
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final report = await _get(txn, id);
      _checkVersion(
        report,
        expectedUpdatedAt,
        expectedRevision: expectedRevision,
      );
      if (report!.status != GdReportStatus.entered) {
        throw GdReportException(
          'not_entered',
          'केवल दर्ज चिह्नित GD का चिह्न निरस्त किया जा सकता है।',
        );
      }
      final now = _nextTime(report.updatedAt);
      report
          .copyWith(
            status: GdReportStatus.voided,
            voidReason: reason,
            voidedAtUtc: now,
            updatedAt: now,
          )
          .validate(persisted: true);
      if (await txn.rawUpdate(voidEnteredSql, [
            reason,
            now,
            now,
            id,
            report.revision,
            expectedUpdatedAt,
          ]) !=
          1) {
        throw GdReportException(
          'stale_report',
          'GD का दर्ज चिह्न निरस्त नहीं हुआ।',
        );
      }
      await AuditTrailService.append(
        txn,
        eventType: 'gd.voided',
        entityType: 'gd_report',
        entityId: '$id',
        details: {'reason': reason},
      );
    });
  }

  Future<void> deleteDraft(int id, {required String expectedUpdatedAt}) async {
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final report = await _get(txn, id);
      _checkVersion(report, expectedUpdatedAt);
      if (report!.status != GdReportStatus.draft) {
        throw GdReportException(
          'not_draft',
          'दर्ज या निरस्त GD का इतिहास हटाया नहीं जा सकता।',
        );
      }
      await txn.delete(tableItems, where: 'report_id = ?', whereArgs: [id]);
      await txn.delete(
        tableReports,
        where: 'id = ? AND status = ?',
        whereArgs: [id, 'draft'],
      );
      await AuditTrailService.append(
        txn,
        eventType: 'gd.draft_deleted',
        entityType: 'gd_report',
        entityId: '$id',
      );
    });
  }

  Future<List<Map<String, Object?>>> audit(int id) async =>
      (await DatabaseHelper.instance.database).query(
        AuditTrailService.tableName,
        where: "entity_type = 'gd_report' AND entity_id = ?",
        whereArgs: ['$id'],
        orderBy: 'id DESC',
        limit: 200,
      );
}
