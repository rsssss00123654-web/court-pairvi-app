import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../models/case_model.dart';
import '../models/dak_intake.dart';
import '../models/dak_record.dart';
import '../services/attachment_vault_service.dart';
import '../services/audit_trail_service.dart';
import '../services/dak_intake_service.dart';
import '../services/pairvi_ai.dart';
import '../utils/constants.dart';
import 'dak_repository.dart';
import 'database_helper.dart';

/// Input, proposals and source ownership are committed to the same encrypted
/// database as the register. No sensitive draft is put in preferences/cache.
abstract interface class DakIntakeStore {
  Future<int> createBatch([String text = '']);
  Future<void> updateInput(int id, String text, {String? error});
  Future<List<DakIntakeBatch>> list();
  Future<DakIntakeBatch> get(int id);
  Future<List<DakIntakeSource>> retainSources(
    int batchId,
    List<PairviAiAttachment> attachments,
  );
  Future<List<PairviAiAttachment>> loadSources(
    List<DakIntakeSource> sources, {
    Map<int, List<int>>? sourcePages,
  });
  Future<void> addCandidates(
    int batchId,
    List<DakIntakeCandidate> candidates, {
    List<DakIntakeSource> requestSources = const [],
    DakIntakeDraft? replacingDraft,
  });
  Future<void> updateDraft(
    DakIntakeDraft draft,
    DakRecord record, {
    bool reviewed = false,
    Map<int, List<int>>? sourcePages,
  });
  Future<void> setError(int id, String message);
  Future<void> merge(List<DakIntakeDraft> drafts);
  Future<int> commit(DakIntakeDraft draft);
  Future<void> deleteBatch(int batchId);
}

class DakIntakeRepository implements DakIntakeStore {
  DakIntakeRepository._();
  static final instance = DakIntakeRepository._();
  static const tableBatches = 'dak_intake_batches';
  static const tableSources = 'dak_intake_sources';
  static const tableDrafts = 'dak_intake_drafts';
  static const markSavedSql = '''
    UPDATE dak_intake_drafts
    SET saved_dak_id = ?, error = '', updated_at_utc = ?
    WHERE id = ? AND saved_dak_id IS NULL AND reviewed = 1 AND updated_at_utc = ?
  ''';
  static const createBatchesSql = '''
    CREATE TABLE IF NOT EXISTS dak_intake_batches (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      input_text TEXT NOT NULL DEFAULT '',
      error TEXT NOT NULL DEFAULT '',
      created_at_utc TEXT NOT NULL,
      updated_at_utc TEXT NOT NULL
    )
  ''';
  static const createSourcesSql = '''
    CREATE TABLE IF NOT EXISTS dak_intake_sources (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      batch_id INTEGER NOT NULL,
      file_name TEXT NOT NULL,
      file_path TEXT NOT NULL UNIQUE,
      file_type TEXT NOT NULL CHECK(file_type IN ('image','pdf')),
      storage_kind TEXT NOT NULL DEFAULT 'vault' CHECK(storage_kind = 'vault'),
      vault_id TEXT NOT NULL UNIQUE,
      mime_type TEXT NOT NULL,
      original_pages_json TEXT NOT NULL,
      fingerprint TEXT NOT NULL,
      FOREIGN KEY(batch_id) REFERENCES dak_intake_batches(id) ON DELETE CASCADE,
      UNIQUE(batch_id, fingerprint)
    )
  ''';
  static const createDraftsSql = '''
    CREATE TABLE IF NOT EXISTS dak_intake_drafts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      batch_id INTEGER NOT NULL,
      candidate_json TEXT NOT NULL,
      record_json TEXT NOT NULL,
      source_pages_json TEXT NOT NULL DEFAULT '{}',
      fingerprint TEXT NOT NULL,
      reviewed INTEGER NOT NULL DEFAULT 0 CHECK(reviewed IN (0,1)),
      saved_dak_id INTEGER,
      error TEXT NOT NULL DEFAULT '',
      updated_at_utc TEXT NOT NULL,
      FOREIGN KEY(batch_id) REFERENCES dak_intake_batches(id) ON DELETE CASCADE,
      UNIQUE(batch_id, fingerprint)
    )
  ''';

  static Future<void> createSchema(DatabaseExecutor db) async {
    await db.execute(createBatchesSql);
    await db.execute(createSourcesSql);
    await db.execute(createDraftsSql);
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dak_intake_pending ON dak_intake_drafts(batch_id,saved_dak_id)',
    );
  }

  Future<int> createBatch([String text = '']) async {
    if (text.length > 30000)
      throw const FormatException('एक बार में 30,000 अक्षर तक लिखें।');
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.insert(tableBatches, {
      'input_text': text,
      'error': '',
      'created_at_utc': now,
      'updated_at_utc': now,
    });
  }

  Future<void> updateInput(int id, String text, {String? error}) async {
    if (text.length > 30000)
      throw const FormatException('एक बार में 30,000 अक्षर तक लिखें।');
    final db = await DatabaseHelper.instance.database;
    if (await db.update(
          tableBatches,
          {
            'input_text': text,
            if (error != null) 'error': error,
            'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [id],
        ) !=
        1) {
      throw StateError('ड्राफ्ट समूह उपलब्ध नहीं है।');
    }
  }

  Future<List<DakIntakeBatch>> list() async {
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        tableBatches,
        orderBy: 'updated_at_utc DESC, id DESC',
      );
      final result = <DakIntakeBatch>[];
      for (final row in rows) {
        result.add(await _batch(txn, row));
      }
      return result;
    });
  }

  Future<DakIntakeBatch> get(int id) async {
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableBatches, where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) throw StateError('ड्राफ्ट समूह उपलब्ध नहीं है।');
      return _batch(txn, rows.single);
    });
  }

  Future<DakIntakeBatch> _batch(
    DatabaseExecutor db,
    Map<String, Object?> row,
  ) async => DakIntakeBatch(
    id: row['id'] as int,
    text: row['input_text'] as String,
    error: row['error'] as String,
    drafts: (await db.query(
      tableDrafts,
      where: 'batch_id = ?',
      whereArgs: [row['id']],
      orderBy: 'id ASC',
    )).map(DakIntakeDraft.fromMap).toList(),
    sources: (await db.query(
      tableSources,
      where: 'batch_id = ?',
      whereArgs: [row['id']],
      orderBy: 'id ASC',
    )).map(DakIntakeSource.fromMap).toList(),
  );

  /// Store the exact selected/cropped source before the provider request. A
  /// retry reuses this owner by content+page mapping, including after restart.
  Future<List<DakIntakeSource>> retainSources(
    int batchId,
    List<PairviAiAttachment> attachments,
  ) async {
    PairviAiClient.validateAttachments(attachments);
    final db = await DatabaseHelper.instance.database;
    final result = <DakIntakeSource>[];
    for (final item in attachments) {
      final originalPages = item.sourcePages.isEmpty
          ? List<int>.generate(item.pages, (i) => i + 1)
          : item.sourcePages;
      final fingerprint = sha256.convert([
        ...item.bytes,
        ...utf8.encode(jsonEncode(originalPages)),
      ]).toString();
      final found = await db.query(
        tableSources,
        where: 'batch_id = ? AND fingerprint = ?',
        whereArgs: [batchId, fingerprint],
      );
      if (found.isNotEmpty) {
        result.add(DakIntakeSource.fromMap(found.single));
        continue;
      }
      final isPdf = item.mimeType == 'application/pdf';
      var name = item.name.replaceAll(RegExp(r'[/\\]'), '_').trim();
      if (name.length > 220) name = name.substring(0, 220);
      if (name.isEmpty) name = isPdf ? 'डाक.pdf' : 'डाक.jpg';
      if (!name.contains('.'))
        name += isPdf
            ? '.pdf'
            : item.mimeType == 'image/png'
            ? '.png'
            : '.jpg';
      final staged = await DatabaseHelper.instance.stageVaultBytes(
        bytes: item.bytes,
        fileName: name,
        fileType: isPdf ? 'pdf' : 'image',
      );
      try {
        final id = await db.transaction((txn) async {
          if ((await txn.query(
            tableBatches,
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [batchId],
          )).isEmpty) {
            throw StateError('ड्राफ्ट समूह उपलब्ध नहीं है।');
          }
          final id = await txn.insert(tableSources, {
            'batch_id': batchId,
            'file_name': staged.fileName,
            'file_path': staged.filePath,
            'file_type': staged.fileType,
            'storage_kind': 'vault',
            'vault_id': staged.vaultId,
            'mime_type': item.mimeType,
            'original_pages_json': jsonEncode(originalPages),
            'fingerprint': fingerprint,
          });
          await DatabaseHelper.instance.commitStagedAttachmentJournal(
            txn,
            vaultId: staged.vaultId!,
            filePath: staged.filePath,
            fileName: staged.fileName,
            fileType: staged.fileType,
            caseId: 0,
          );
          return id;
        });
        result.add(
          DakIntakeSource(
            id: id,
            batchId: batchId,
            name: staged.fileName,
            filePath: staged.filePath,
            fileType: staged.fileType,
            vaultId: staged.vaultId!,
            mimeType: item.mimeType,
            originalPages: originalPages,
            fingerprint: fingerprint,
          ),
        );
      } catch (_) {
        await DatabaseHelper.instance.discardPendingVaultAttachment(
          staged.vaultId!,
        );
        rethrow;
      }
    }
    return result;
  }

  Future<List<PairviAiAttachment>> loadSources(
    List<DakIntakeSource> sources, {
    Map<int, List<int>>? sourcePages,
  }) async {
    final result = <PairviAiAttachment>[];
    for (final source in sources) {
      final preview = await AttachmentVaultService.instance.createPreview(
        vaultPath: source.filePath,
        originalFileName: source.name,
      );
      try {
        var bytes = await preview.file.readAsBytes();
        final assigned = sourcePages?[source.id] ?? source.originalPages;
        final positions = source.localPagesFor(assigned);
        // Keep retained PDF order and its provenance mapping aligned, even
        // when physical page numbers were supplied in a different order.
        final pages = [for (final pos in positions) source.originalPages[pos - 1]];
        if (pages.isEmpty)
          throw const FormatException(
            'फिर पढ़ने के लिए उपलब्ध स्रोत पृष्ठ चुनें।',
          );
        if (source.fileType == 'pdf' &&
            pages.length != source.originalPages.length) {
          await pdfrxFlutterInitialize();
          final original = await PdfDocument.openData(bytes);
          PdfDocument? subset;
          try {
            subset = await PdfDocument.createNew(
              sourceName: 'dak-retry-${source.id}',
            );
            subset.pages = [
              for (final pos in positions) original.pages[pos - 1],
            ];
            bytes = await subset.encodePdf();
          } finally {
            await subset?.dispose();
            await original.dispose();
          }
        }
        result.add(
          PairviAiAttachment(
            name: source.name,
            bytes: bytes,
            mimeType: source.mimeType,
            pages: pages.length,
            sourcePages: pages,
          ),
        );
      } finally {
        await preview.dispose();
      }
    }
    PairviAiClient.validateAttachments(result);
    return result;
  }

  Future<void> addCandidates(
    int batchId,
    List<DakIntakeCandidate> candidates, {
    List<DakIntakeSource> requestSources = const [],
    DakIntakeDraft? replacingDraft,
  }) async {
    if (candidates.isEmpty)
      throw const FormatException(
        'कोई डाक नहीं मिली। पूरा पाठ लिखें या फिर पहचान कराएँ।',
      );
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      if ((await txn.query(
        tableBatches,
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [batchId],
      )).isEmpty) {
        throw StateError('ड्राफ्ट समूह उपलब्ध नहीं है।');
      }
      for (final source in requestSources) {
        if (source.batchId != batchId ||
            (await txn.query(
              tableSources,
              columns: ['id'],
              where: 'id = ? AND batch_id = ?',
              whereArgs: [source.id, batchId],
            )).isEmpty) {
          throw const FormatException(
            'डाक का स्रोत इस ड्राफ्ट समूह का नहीं है।',
          );
        }
      }
      if (replacingDraft != null) {
        final rows = await txn.query(
          tableDrafts,
          where: 'id = ? AND batch_id = ? AND saved_dak_id IS NULL AND updated_at_utc = ?',
          whereArgs: [replacingDraft.id, batchId, replacingDraft.updatedAt],
        );
        if (rows.length != 1)
          throw StateError('यह ड्राफ्ट बदल गया है। पहचान दोबारा खोलें।');
        if (DakIntakeDraft.fromMap(rows.single).hasReviewWork) {
          throw StateError('सुधारी हुई डाक को बदलना सुरक्षित नहीं है। फॉर्म में नई पहचान की समीक्षा करें।');
        }
      }
      final previousTyped = <String>{};
      if (replacingDraft == null && candidates.any((c) => c.isTypedPaste)) {
        final prior = await txn.query(tableDrafts, columns: ['candidate_json'],
            where: 'batch_id = ?', whereArgs: [batchId]);
        for (final row in prior) {
          final data = jsonDecode(row['candidate_json'] as String);
          if (data is Map && data['isTypedPaste'] == true && data['originalText'] is String) {
            previousTyped.add(_typedSourceKey(data['originalText'] as String));
          }
        }
      }
      var replacementFound = false, keepPrevious = false;
      for (final candidate in candidates) {
        if (candidate.isTypedPaste && previousTyped.contains(_typedSourceKey(candidate.originalText))) continue;
        final mapping = <int, List<int>>{};
        for (final page in candidate.sourcePages) {
          if (page.attachmentIndex < 0 ||
              page.attachmentIndex >= requestSources.length)
            continue;
          final source = requestSources[page.attachmentIndex];
          if (source.originalPages.contains(page.page)) {
            final pages = mapping.putIfAbsent(source.id, () => []);
            if (!pages.contains(page.page)) pages.add(page.page);
          }
        }
        final normalizedFields = <String, String>{};
        for (final entry in candidate.fields.entries) {
          if (!candidate.category.fieldsForSubject(candidate.fields['subject'] ?? '').contains(entry.key) ||
              entry.value.length > DakRecord.fieldValueLimit(entry.key))
            continue;
          if (entry.key == 'next_date' && !DakRecord.validDate(entry.value))
            continue;
          normalizedFields[entry.key] = entry.value;
        }
        final record = DakRecord(
          receivedDate: AppConstants.todayYmd(),
          category: candidate.category,
          fields: normalizedFields,
          dueDate: normalizedFields['next_date'] ?? '',
          sourceText: candidate.originalText,
          informationText:
              candidate.originalText.length <= DakRecord.maxInformationLength
              ? candidate.originalText
              : '',
        );
        record.validate();
        final fingerprint = _fingerprint(candidate, mapping);
        final existing = await txn.query(
          tableDrafts,
          columns: ['id'],
          where: 'batch_id = ? AND fingerprint = ?',
          whereArgs: [batchId, fingerprint],
        );
        if (existing.isNotEmpty) {
          replacementFound = true;
          if (existing.single['id'] == replacingDraft?.id) keepPrevious = true;
          // A repeat request must preserve reviewed corrections and the saved marker.
          continue;
        }
        await txn.insert(tableDrafts, {
          'batch_id': batchId,
          'candidate_json': jsonEncode(candidate.toJson()),
          'record_json': jsonEncode(record.toMap()),
          'source_pages_json': _pagesJson(mapping),
          'fingerprint': fingerprint,
          'reviewed': 0,
          'error': '',
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        replacementFound = true;
      }
      if (replacingDraft != null && replacementFound) {
        // Remove only the old uncommitted proposal after all replacement
        // drafts have been durably inserted in this same transaction.
        if (!keepPrevious)
          await txn.delete(
            tableDrafts,
            where: 'id = ? AND saved_dak_id IS NULL',
            whereArgs: [replacingDraft.id],
          );
      }
      await txn.update(
        tableBatches,
        {
          'error': '',
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [batchId],
      );
    });
  }

  static String _typedSourceKey(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');

  static String _pagesJson(Map<int, List<int>> pages) =>
      jsonEncode({for (final e in pages.entries) '${e.key}': e.value});
  static String _fingerprint(DakIntakeCandidate c, Map<int, List<int>> pages) =>
      sha256
          .convert(
            utf8.encode(
              jsonEncode({'candidate': c.toJson(), 'pages': _pagesJson(pages)}),
            ),
          )
          .toString();

  Future<void> updateDraft(
    DakIntakeDraft draft,
    DakRecord record, {
    bool reviewed = false,
    Map<int, List<int>>? sourcePages,
  }) async {
    record.validate();
    if (sourcePages != null) {
      final batch = await get(draft.batchId);
      for (final entry in sourcePages.entries) {
        final source = batch.sources
            .where((s) => s.id == entry.key)
            .firstOrNull;
        if (source == null ||
            entry.value.isEmpty ||
            entry.value.toSet().length != entry.value.length ||
            entry.value.any((page) => !source.originalPages.contains(page))) {
          throw const FormatException('डाक के उपलब्ध स्रोत पृष्ठ चुनें।');
        }
      }
    }
    final db = await DatabaseHelper.instance.database;
    final changed = await db.update(
      tableDrafts,
      {
        'record_json': jsonEncode(record.toMap()),
        'reviewed': reviewed ? 1 : 0,
        if (sourcePages != null) 'source_pages_json': _pagesJson(sourcePages),
        'error': '',
        'updated_at_utc': DakRepository.nextVersion(draft.updatedAt),
      },
      where: 'id = ? AND saved_dak_id IS NULL AND updated_at_utc = ?',
      whereArgs: [draft.id, draft.updatedAt],
    );
    if (changed != 1)
      throw StateError(
        'ड्राफ्ट बदल चुका है या पहले सुरक्षित हो चुका है। दोबारा खोलें।',
      );
  }

  Future<void> setError(int id, String message) async {
    final db = await DatabaseHelper.instance.database;
    await db.update(
      tableDrafts,
      {'error': message},
      where: 'id = ? AND saved_dak_id IS NULL',
      whereArgs: [id],
    );
  }

  Future<void> merge(List<DakIntakeDraft> drafts) async {
    if (drafts.length < 2 ||
        drafts.map((d) => d.id).toSet().length != drafts.length ||
        drafts.any((d) => d.saved || d.batchId != drafts.first.batchId)) {
      throw const FormatException(
        'एक ही समूह के कम से कम दो अधूरे ड्राफ्ट चुनें।',
      );
    }
    final batch = await get(drafts.first.batchId);
    final candidate = DakIntakeService.merge(
      drafts
          .map(
            (d) => d.candidate.copyWith(
              category: d.record.category,
              fields: d.record.fields,
              // A value explicitly reviewed in the form is no longer an
              // unresolved OCR conflict. The original candidate retains the
              // audit metadata; other unresolved conflicts remain blocked.
              conflictedFields: d.reviewed
                  ? d.candidate.conflictedFields.where((key) => d.record.value(key).trim().isEmpty)
                  : d.candidate.conflictedFields,
              // Request-local index zero can refer to a different file on a
              // later retry. Rebase provenance to durable batch source IDs.
              sourcePages: [
                for (final entry in d.sourcePages.entries)
                  for (final page in entry.value)
                    DakIntakeSourcePage(
                      attachmentIndex: batch.sources.indexWhere(
                        (s) => s.id == entry.key,
                      ),
                      documentName: batch.sources
                          .firstWhere((s) => s.id == entry.key)
                          .name,
                      page: page,
                      uploadedPage: page,
                    ),
              ],
            ),
          )
          .toList(),
    );
    final pages = <int, List<int>>{};
    for (final d in drafts) {
      for (final e in d.sourcePages.entries) {
        pages[e.key] = {...?pages[e.key], ...e.value}.toList()..sort();
      }
    }
    final record = DakIntakeService.mergeRecords(
      drafts.map((draft) => draft.record).toList(),
      candidate: candidate,
    );
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      for (final d in drafts) {
        final rows = await txn.query(
          tableDrafts,
          where: 'id = ? AND saved_dak_id IS NULL AND updated_at_utc = ?',
          whereArgs: [d.id, d.updatedAt],
        );
        if (rows.length != 1)
          throw StateError('ड्राफ्ट बदल चुका है। दोबारा खोलें।');
      }
      await txn.update(
        tableDrafts,
        {
          'candidate_json': jsonEncode(candidate.toJson()),
          'record_json': jsonEncode(record.toMap()),
          'source_pages_json': _pagesJson(pages),
          'fingerprint': _fingerprint(candidate, pages),
          'reviewed': 0,
          'error': '',
          'updated_at_utc': DakRepository.nextVersion(drafts.first.updatedAt),
        },
        where: 'id = ?',
        whereArgs: [drafts.first.id],
      );
      for (final d in drafts.skip(1)) {
        await txn.delete(tableDrafts, where: 'id = ?', whereArgs: [d.id]);
      }
    });
  }

  /// Each record owns a separate encrypted copy. Deleting one record cannot
  /// remove another record's source; PDF copies contain only its chosen pages.
  Future<int> commit(DakIntakeDraft draft) async {
    final freshBatch = await get(draft.batchId);
    final fresh = freshBatch.drafts.firstWhere((d) => d.id == draft.id);
    if (fresh.saved) return fresh.savedDakId!;
    if (fresh.updatedAt != draft.updatedAt) {
      throw StateError('ड्राफ्ट बदल चुका है। दोबारा खोलकर जाँचें।');
    }
    if (!fresh.reviewed)
      throw const FormatException('पहले इस डाक की जानकारी जाँचें।');
    if (fresh.candidate.requiresSource && fresh.sourcePages.isEmpty) {
      throw const FormatException('इस डाक के स्रोत पृष्ठ चुनें।');
    }
    final staged = <AttachmentItem>[];
    try {
      for (final entry in fresh.sourcePages.entries) {
        final source = freshBatch.sources.firstWhere((s) => s.id == entry.key);
        if (entry.value.isEmpty ||
            entry.value.any((p) => !source.originalPages.contains(p)))
          throw const FormatException('स्रोत पृष्ठ उपलब्ध नहीं है।');
        final preview = await AttachmentVaultService.instance.createPreview(
          vaultPath: source.filePath,
          originalFileName: source.name,
        );
        try {
          var bytes = await preview.file.readAsBytes();
          if (source.fileType == 'pdf' &&
              entry.value.toSet().length != source.originalPages.length) {
            await pdfrxFlutterInitialize();
            final original = await PdfDocument.openData(bytes);
            PdfDocument? selected;
            try {
              selected = await PdfDocument.createNew(
                sourceName: 'dak-draft-${fresh.id}',
              );
              final positions =
                  entry.value
                      .map((p) => source.originalPages.indexOf(p))
                      .toSet()
                      .toList()
                    ..sort();
              selected.pages = [
                for (final position in positions) original.pages[position],
              ];
              bytes = await selected.encodePdf();
            } finally {
              await selected?.dispose();
              await original.dispose();
            }
          }
          staged.add(
            await DatabaseHelper.instance.stageVaultBytes(
              bytes: bytes,
              fileName: source.name,
              fileType: source.fileType,
            ),
          );
        } finally {
          await preview.dispose();
        }
      }
      return await DakRepository.instance.save(
        fresh.record,
        stagedAttachments: staged,
        intakeDraftId: fresh.id,
        intakeDraftVersion: fresh.updatedAt,
      );
    } catch (_) {
      for (final file in staged) {
        // The original source remains owned by the draft. Only uncommitted
        // copies are discarded. A committed marker always wins on retry.
        try {
          await DatabaseHelper.instance.discardPendingVaultAttachment(
            file.vaultId!,
          );
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> deleteBatch(int batchId) async {
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final sources = await txn.query(
        tableSources,
        where: 'batch_id = ?',
        whereArgs: [batchId],
      );
      for (final source in sources) {
        await txn.insert(DatabaseHelper.tableAttachmentFileJournal, {
          'file_path': source['file_path'],
          'storage_kind': 'vault',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
      // The inherited database can have foreign_keys disabled. Always remove
      // children explicitly inside the same transaction.
      await txn.delete(
        tableDrafts,
        where: 'batch_id = ?',
        whereArgs: [batchId],
      );
      await txn.delete(
        tableSources,
        where: 'batch_id = ?',
        whereArgs: [batchId],
      );
      await txn.delete(tableBatches, where: 'id = ?', whereArgs: [batchId]);
      await AuditTrailService.append(
        txn,
        eventType: 'dak.intake_discarded',
        entityType: 'dak_intake',
        entityId: '$batchId',
        details: {'source_count': sources.length},
      );
    });
    await DatabaseHelper.instance.processPendingAttachmentFileDeletions();
  }
}
