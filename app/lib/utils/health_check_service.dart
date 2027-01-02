import 'package:flutter/services.dart';

import '../database/database_helper.dart';
import '../database/dak_repository.dart';
import '../services/attachment_vault_service.dart';
import 'diagnostics_service.dart';
import 'secure_settings.dart';

enum HealthCheckStatus { healthy, warning, problem }

class HealthCheckItem {
  const HealthCheckItem({
    required this.id,
    required this.title,
    required this.status,
    required this.detail,
    required this.action,
  });

  final String id;
  final String title;
  final HealthCheckStatus status;
  final String detail;
  final String action;
}

typedef IntegrityProbe = Future<List<String>> Function();
typedef CountProbe = Future<int> Function();
typedef BackupTimestampProbe = Future<String?> Function();
typedef FreeSpaceProbe = Future<int?> Function();

class HealthCheckService {
  HealthCheckService({
    IntegrityProbe? integrityProbe,
    CountProbe? foreignKeyViolationProbe,
    CountProbe? missingVaultFileProbe,
    BackupTimestampProbe? backupTimestampProbe,
    FreeSpaceProbe? freeSpaceProbe,
    CountProbe? legacyAttachmentCountProbe,
  }) : _integrityProbe = integrityProbe ?? _readIntegrity,
       _foreignKeyViolationProbe =
           foreignKeyViolationProbe ?? _countForeignKeyViolations,
       _missingVaultFileProbe =
           missingVaultFileProbe ?? _countMissingVaultFiles,
       _backupTimestampProbe = backupTimestampProbe ?? _readLastBackupTimestamp,
       _freeSpaceProbe = freeSpaceProbe ?? _readAvailableStorageBytes,
       _legacyAttachmentCountProbe =
           legacyAttachmentCountProbe ?? _countLegacyAttachments;

  static final HealthCheckService instance = HealthCheckService();

  static const Duration backupWarningAge = Duration(days: 30);
  static const int lowStorageWarningBytes = 100 * 1024 * 1024;
  static const String lastBackupStorageKey = 'health_last_full_backup_utc';
  static const MethodChannel _platform = MethodChannel(
    'com.pairvi.register/health',
  );

  final IntegrityProbe _integrityProbe;
  final CountProbe _foreignKeyViolationProbe;
  final CountProbe _missingVaultFileProbe;
  final BackupTimestampProbe _backupTimestampProbe;
  final FreeSpaceProbe _freeSpaceProbe;
  final CountProbe _legacyAttachmentCountProbe;

  Future<List<HealthCheckItem>> runChecks({DateTime? now}) async {
    final checkedAt = (now ?? DateTime.now()).toUtc();
    return <HealthCheckItem>[
      await _safelyRun('database', 'डेटाबेस की अखंडता', _checkDatabase),
      await _safelyRun(
        'relations',
        'Foreign-key / केस लिंक जाँच',
        _checkRelations,
      ),
      await _safelyRun('vault', 'Encrypted Vault फ़ाइलें', _checkVaultFiles),
      await _safelyRun(
        'backup',
        'अंतिम पूर्ण बैकअप',
        () => _checkBackupAge(checkedAt),
      ),
      await _safelyRun('storage', 'डिवाइस में खाली जगह', _checkFreeSpace),
      await _safelyRun(
        'legacyAttachments',
        'पुराने Attachments की स्थिति',
        _checkLegacyAttachments,
      ),
    ];
  }

  Future<HealthCheckItem> _safelyRun(
    String id,
    String title,
    Future<HealthCheckItem> Function() check,
  ) async {
    try {
      return await check();
    } catch (_) {
      final component = switch (id) {
        'database' => DiagnosticComponent.healthDatabase,
        'relations' => DiagnosticComponent.healthRelations,
        'vault' => DiagnosticComponent.healthVault,
        'backup' => DiagnosticComponent.healthBackup,
        'storage' => DiagnosticComponent.healthStorage,
        'legacyAttachments' => DiagnosticComponent.healthVault,
        _ => DiagnosticComponent.healthService,
      };
      DiagnosticsService.instance.record(
        code: DiagnosticErrorCode.healthCheckFailed,
        component: component,
      );
      return HealthCheckItem(
        id: id,
        title: title,
        status: HealthCheckStatus.problem,
        detail: 'यह जाँच पूरी नहीं हो सकी।',
        action: 'ऐप को फिर खोलकर जाँच दोहराएँ। कोई डेटा अपने-आप बदला या हटाया नहीं गया।',
      );
    }
  }

  Future<HealthCheckItem> _checkDatabase() async {
    final results = await _integrityProbe();
    final healthy =
        results.length == 1 && results.single.trim().toLowerCase() == 'ok';
    return HealthCheckItem(
      id: 'database',
      title: 'डेटाबेस की अखंडता',
      status: healthy ? HealthCheckStatus.healthy : HealthCheckStatus.problem,
      detail: healthy
          ? 'SQLite integrity_check सफल रहा।'
          : 'डेटाबेस अखंडता जाँच में समस्या मिली।',
      action: healthy ? 'अभी किसी कार्रवाई की आवश्यकता नहीं है।' : 'ऐप में बदलाव रोकें और उपलब्ध सुरक्षित बैकअप को अलग सुरक्षित स्थान पर रखें। डेटा को स्वतः repair न करें।',
    );
  }

  Future<HealthCheckItem> _checkRelations() async {
    final violations = await _foreignKeyViolationProbe();
    final healthy = violations == 0;
    return HealthCheckItem(
      id: 'relations',
      title: 'Foreign-key / केस लिंक जाँच',
      status: healthy ? HealthCheckStatus.healthy : HealthCheckStatus.problem,
      detail: healthy
          ? 'डेटाबेस constraints और ऐप के केस-संबंधित रिकॉर्ड में कोई orphan link नहीं मिला।'
          : '$violations रिकॉर्ड लिंक जाँच में असंगत मिले।',
      action: healthy ? 'अभी किसी कार्रवाई की आवश्यकता नहीं है।' : 'संबंधित रिकॉर्ड में बदलाव रोकें। सुरक्षित बैकअप बनाकर तकनीकी समीक्षा कराएँ; ऐप इन्हें स्वतः नहीं हटाएगा।',
    );
  }

  Future<HealthCheckItem> _checkVaultFiles() async {
    final missing = await _missingVaultFileProbe();
    final healthy = missing == 0;
    return HealthCheckItem(
      id: 'vault',
      title: 'Encrypted Vault फ़ाइलें',
      status: healthy ? HealthCheckStatus.healthy : HealthCheckStatus.problem,
      detail: healthy
          ? 'सभी दर्ज encrypted attachments उपलब्ध हैं।'
          : '$missing encrypted attachment फ़ाइलें उपलब्ध नहीं मिलीं।',
      action: healthy ? 'अभी किसी कार्रवाई की आवश्यकता नहीं है।' : 'फ़ाइलें दोबारा import या verified backup से restore करने से पहले मूल फ़ाइलें/बैकअप जाँचें।',
    );
  }

  Future<HealthCheckItem> _checkLegacyAttachments() async {
    final count = await _legacyAttachmentCountProbe();
    final hasLegacyAttachments = count > 0;
    return HealthCheckItem(
      id: 'legacyAttachments',
      title: 'पुराने Attachments की स्थिति',
      status: hasLegacyAttachments
          ? HealthCheckStatus.warning
          : HealthCheckStatus.healthy,
      detail: hasLegacyAttachments
          ? '$count पुराने attachments अभी encrypted vault में migrate नहीं हुए हैं।'
          : 'कोई legacy attachment शेष नहीं है।',
      action: hasLegacyAttachments
          ? 'पहले पूर्ण encrypted backup बनाएँ और उसे डिवाइस से अलग सुरक्षित रखें। यह जाँच केवल गिनती करती है; migration या deletion स्वतः नहीं होगा।'
          : 'अभी किसी कार्रवाई की आवश्यकता नहीं है।',
    );
  }

  Future<HealthCheckItem> _checkBackupAge(DateTime now) async {
    final raw = await _backupTimestampProbe();
    final timestamp = raw == null ? null : DateTime.tryParse(raw)?.toUtc();
    if (timestamp == null) {
      return const HealthCheckItem(
        id: 'backup',
        title: 'अंतिम पूर्ण बैकअप',
        status: HealthCheckStatus.warning,
        detail: 'इस डिवाइस पर सफल पूर्ण encrypted backup का समय दर्ज नहीं है।',
        action: 'पूर्ण encrypted backup बनाएँ और उसे डिवाइस से अलग सुरक्षित स्थान पर सहेजें।',
      );
    }

    final age = now.difference(timestamp);
    if (age.isNegative) {
      return const HealthCheckItem(
        id: 'backup',
        title: 'अंतिम पूर्ण बैकअप',
        status: HealthCheckStatus.warning,
        detail: 'बैकअप समय रिकॉर्ड मान्य नहीं है।',
        action:
            'नया पूर्ण encrypted backup बनाएँ और उसे सुरक्षित स्थान पर सहेजें।',
      );
    }

    final days = age.inDays;
    final fresh = age <= backupWarningAge;
    return HealthCheckItem(
      id: 'backup',
      title: 'अंतिम पूर्ण बैकअप',
      status: fresh ? HealthCheckStatus.healthy : HealthCheckStatus.warning,
      detail: 'अंतिम backup generation लगभग $days दिन पहले दर्ज हुई।',
      action: fresh ? 'नवीनतम backup की कॉपी डिवाइस से अलग सुरक्षित रखें।' : 'बैकअप 30 दिन से पुराना है। नया पूर्ण encrypted backup बनाएँ और restore योग्य कॉपी अलग सुरक्षित रखें।',
    );
  }

  Future<HealthCheckItem> _checkFreeSpace() async {
    final bytes = await _freeSpaceProbe();
    if (bytes == null || bytes < 0) {
      return const HealthCheckItem(
        id: 'storage',
        title: 'डिवाइस में खाली जगह',
        status: HealthCheckStatus.warning,
        detail: 'डिवाइस की उपलब्ध जगह पढ़ी नहीं जा सकी।',
        action: 'फ़ोन की Settings > Storage में खाली जगह जाँचें।',
      );
    }

    final freeMb = bytes ~/ (1024 * 1024);
    final enough = bytes >= lowStorageWarningBytes;
    return HealthCheckItem(
      id: 'storage',
      title: 'डिवाइस में खाली जगह',
      status: enough ? HealthCheckStatus.healthy : HealthCheckStatus.warning,
      detail: 'लगभग $freeMb MB जगह उपलब्ध है।',
      action: enough ? 'अभी किसी कार्रवाई की आवश्यकता नहीं है।' : 'खाली जगह 100 MB से कम है। अनावश्यक फ़ाइलें सुरक्षित रूप से हटाएँ या दूसरे storage में स्थान खाली करें।',
    );
  }

  static Future<List<String>> _readIntegrity() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('PRAGMA integrity_check');
    return rows.map((row) => row.values.first.toString()).toList();
  }

  static Future<int> _countForeignKeyViolations() async {
    final db = await DatabaseHelper.instance.database;
    final pragmaRows = await db.rawQuery('PRAGMA foreign_key_check');
    var violations = pragmaRows.length;

    // Existing schema versions use application-managed case_id links rather
    // than declared SQL REFERENCES. Check those links explicitly as well.
    const childTables = <String>[
      DatabaseHelper.tableHistory,
      DatabaseHelper.tableWitnesses,
      DatabaseHelper.tableAccused,
      DatabaseHelper.tableAttachments,
      DatabaseHelper.tableCaseChecklistItems,
    ];
    for (final table in childTables) {
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS count FROM $table child '
        'LEFT JOIN ${DatabaseHelper.tableCases} parent '
        'ON parent.id = child.case_id WHERE parent.id IS NULL',
      );
      violations += (rows.first['count'] as num?)?.toInt() ?? 0;
    }
    for (final column in <String>['case_id', 'related_case_id']) {
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS count FROM ${DatabaseHelper.tableRelatedCases} child '
        'LEFT JOIN ${DatabaseHelper.tableCases} parent '
        'ON parent.id = child.$column WHERE parent.id IS NULL',
      );
      violations += (rows.first['count'] as num?)?.toInt() ?? 0;
    }
    return violations;
  }

  static Future<int> _countMissingVaultFiles() async {
    final db = await DatabaseHelper.instance.database;
    var missing = 0;
    for (final table in [DatabaseHelper.tableAttachments,
        DakRepository.tableAttachments, 'dak_intake_sources']) {
      var lastId = 0;
      while (true) {
        final rows = await db.query(table, columns: ['id', 'file_path'],
            where: table == DatabaseHelper.tableAttachments
                ? 'id > ? AND storage_kind = ?' : 'id > ?',
            whereArgs: table == DatabaseHelper.tableAttachments
                ? [lastId, 'vault'] : [lastId], orderBy: 'id ASC', limit: 128);
        if (rows.isEmpty) break;
        for (final row in rows) {
          final path = (row['file_path'] ?? '').toString();
          if (path.isEmpty || !await AttachmentVaultService.instance.isAvailableVaultFile(path)) {
            missing++;
          }
        }
        lastId = rows.last['id'] as int;
      }
    }
    return missing;
  }

  static Future<int> _countLegacyAttachments() =>
      DatabaseHelper.instance.getLegacyAttachmentCount();

  static Future<String?> _readLastBackupTimestamp() =>
      SecureSettings.read(lastBackupStorageKey);

  static Future<int?> _readAvailableStorageBytes() =>
      _platform.invokeMethod<int>('availableStorageBytes');
}
