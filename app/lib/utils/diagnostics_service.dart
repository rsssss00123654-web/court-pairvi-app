import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:ui' show PlatformDispatcher, TargetPlatform;

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../database/database_helper.dart';

/// Stable, privacy-safe diagnostic identifiers. Never add user or case text.
enum DiagnosticErrorCode {
  startupRecoveryFailed('S09-001'),
  startupRecoveryRetryFailed('S09-002'),
  flutterFrameworkError('S09-003'),
  unhandledAsyncError('S09-004'),
  healthCheckFailed('S09-005');

  const DiagnosticErrorCode(this.value);
  final String value;
}

/// Fixed component labels prevent callers from passing arbitrary text to logs.
enum DiagnosticComponent {
  startupRecovery,
  flutterFramework,
  asyncRuntime,
  healthDatabase,
  healthRelations,
  healthVault,
  healthBackup,
  healthStorage,
  healthService,
}

class DiagnosticMetadata {
  const DiagnosticMetadata({
    required this.appVersion,
    required this.buildNumber,
    required this.schemaVersion,
    required this.platform,
  });

  final String appVersion;
  final String buildNumber;
  final int schemaVersion;
  final TargetPlatform platform;
}

typedef DiagnosticMetadataLoader = Future<DiagnosticMetadata> Function();
typedef DiagnosticLogSink = void Function(String safeJsonLine);

class _PendingDiagnosticEvent {
  const _PendingDiagnosticEvent({
    required this.code,
    required this.component,
    required this.timestampUtc,
  });

  final DiagnosticErrorCode code;
  final DiagnosticComponent component;
  final DateTime timestampUtc;
}

/// Emits only allow-listed diagnostic codes and technical build metadata.
///
/// Events are written to the local Dart diagnostic log stream. They are not
/// stored in case data and are never uploaded to a server. The API intentionally
/// accepts no exception, stack trace, path, SQL, case ID, or free-form message.
class DiagnosticsService {
  DiagnosticsService({
    DiagnosticMetadataLoader? metadataLoader,
    DiagnosticLogSink? logSink,
    DateTime Function()? clock,
    int maxPendingEvents = 20,
  })  : _metadataLoader = metadataLoader ?? _loadPlatformMetadata,
        _logSink = logSink ?? _writeToLocalLog,
        _clock = clock ?? DateTime.now,
        _maxPendingEvents = maxPendingEvents < 1 ? 1 : maxPendingEvents;

  static final DiagnosticsService instance = DiagnosticsService();

  final DiagnosticMetadataLoader _metadataLoader;
  final DiagnosticLogSink _logSink;
  final DateTime Function() _clock;
  final int _maxPendingEvents;
  final List<_PendingDiagnosticEvent> _pendingEvents = [];

  DiagnosticMetadata? _metadata;
  Future<void>? _initialization;
  bool _globalHandlersInstalled = false;

  /// Install safe handlers before startup work can fail.
  ///
  /// Raw error objects and stack traces are deliberately not forwarded to
  /// Flutter's default error logger, because they can contain private data.
  void installGlobalHandlers() {
    if (_globalHandlersInstalled) return;

    FlutterError.onError = (_) {
      record(
        code: DiagnosticErrorCode.flutterFrameworkError,
        component: DiagnosticComponent.flutterFramework,
      );
    };

    PlatformDispatcher.instance.onError = (_, __) {
      record(
        code: DiagnosticErrorCode.unhandledAsyncError,
        component: DiagnosticComponent.asyncRuntime,
      );
      return true;
    };

    _globalHandlersInstalled = true;
  }

  /// Load package metadata after runApp; early errors are buffered safely.
  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    DiagnosticMetadata loaded;
    try {
      loaded = await _metadataLoader();
    } catch (_) {
      // Do not include the metadata/plugin exception in diagnostics.
      loaded = DiagnosticMetadata(
        appVersion: 'unknown',
        buildNumber: 'unknown',
        schemaVersion: DatabaseHelper.schemaVersion,
        platform: defaultTargetPlatform,
      );
    }

    _metadata = _sanitizeMetadata(loaded);
    final pending = List<_PendingDiagnosticEvent>.of(_pendingEvents);
    _pendingEvents.clear();
    for (final event in pending) {
      _writeEvent(event, _metadata!);
    }
  }

  /// Record one stable error code and one fixed component label.
  void record({
    required DiagnosticErrorCode code,
    required DiagnosticComponent component,
  }) {
    final event = _PendingDiagnosticEvent(
      code: code,
      component: component,
      timestampUtc: _clock().toUtc(),
    );
    final metadata = _metadata;
    if (metadata != null) {
      _writeEvent(event, metadata);
      return;
    }

    if (_pendingEvents.length >= _maxPendingEvents) {
      _pendingEvents.removeAt(0);
    }
    _pendingEvents.add(event);
  }

  DiagnosticMetadata _sanitizeMetadata(DiagnosticMetadata metadata) {
    return DiagnosticMetadata(
      appVersion: _safeToken(metadata.appVersion),
      buildNumber: _safeToken(metadata.buildNumber),
      schemaVersion: metadata.schemaVersion < 0 ? 0 : metadata.schemaVersion,
      platform: metadata.platform,
    );
  }

  String _safeToken(String value) {
    final token = value.trim();
    if (token.isEmpty ||
        token.length > 32 ||
        !RegExp(r'^[A-Za-z0-9.+_-]+$').hasMatch(token)) {
      return 'unknown';
    }
    return token;
  }

  void _writeEvent(
    _PendingDiagnosticEvent event,
    DiagnosticMetadata metadata,
  ) {
    final payload = <String, Object>{
      'format_version': 1,
      'timestamp_utc': event.timestampUtc.toIso8601String(),
      'error_code': event.code.value,
      'component': event.component.name,
      'app_version': metadata.appVersion,
      'build_number': metadata.buildNumber,
      'schema_version': metadata.schemaVersion,
      'platform': metadata.platform.name,
    };

    try {
      _logSink(jsonEncode(payload));
    } catch (_) {
      // Diagnostics must never break the user-facing application.
    }
  }

  static Future<DiagnosticMetadata> _loadPlatformMetadata() async {
    final info = await PackageInfo.fromPlatform();
    return DiagnosticMetadata(
      appVersion: info.version,
      buildNumber: info.buildNumber,
      schemaVersion: DatabaseHelper.schemaVersion,
      platform: defaultTargetPlatform,
    );
  }

  static void _writeToLocalLog(String message) {
    developer.log(
      message,
      name: 'court_pairvi.diagnostics',
      level: 1000,
    );
  }
}
