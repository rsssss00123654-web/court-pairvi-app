import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/diagnostics_service.dart';
import 'package:court_pairvi_register/database/database_helper.dart';

void main() {
  group('DiagnosticsService privacy contract', () {
    final fixedTime = DateTime.utc(2026, 12, 9, 12, 30);

    DiagnosticMetadata metadata() => const DiagnosticMetadata(
          appVersion: '2.3.0',
          buildNumber: '42',
          schemaVersion: 14,
          platform: TargetPlatform.android,
        );

    test('queues early events and emits only safe metadata after initialization',
        () async {
      final output = <String>[];
      final service = DiagnosticsService(
        metadataLoader: () async => metadata(),
        logSink: output.add,
        clock: () => fixedTime,
      );

      service.record(
        code: DiagnosticErrorCode.startupRecoveryFailed,
        component: DiagnosticComponent.startupRecovery,
      );
      expect(output, isEmpty);

      await service.initialize();

      expect(output, hasLength(1));
      final event = jsonDecode(output.single) as Map<String, dynamic>;
      expect(event, {
        'format_version': 1,
        'timestamp_utc': fixedTime.toIso8601String(),
        'error_code': 'S09-001',
        'component': 'startupRecovery',
        'app_version': '2.3.0',
        'build_number': '42',
        'schema_version': 14,
        'platform': 'android',
      });
    });

    test('does not leak metadata-provider exception text', () async {
      final output = <String>[];
      final service = DiagnosticsService(
        metadataLoader: () async =>
            throw StateError('PRIVATE_CASE_NAME CNR-123 PLAINTEXT_KEY'),
        logSink: output.add,
        clock: () => fixedTime,
      );

      service.record(
        code: DiagnosticErrorCode.healthCheckFailed,
        component: DiagnosticComponent.healthDatabase,
      );
      await service.initialize();

      expect(output, hasLength(1));
      final encoded = output.single;
      expect(encoded, isNot(contains('PRIVATE_CASE_NAME')));
      expect(encoded, isNot(contains('CNR-123')));
      expect(encoded, isNot(contains('PLAINTEXT_KEY')));
      final event = jsonDecode(encoded) as Map<String, dynamic>;
      expect(event['app_version'], 'unknown');
      expect(event['build_number'], 'unknown');
      expect(event['schema_version'], DatabaseHelper.schemaVersion);
    });

    test('rejects unsafe package metadata tokens', () async {
      final output = <String>[];
      final service = DiagnosticsService(
        metadataLoader: () async => const DiagnosticMetadata(
          appVersion: '/private/case/name',
          buildNumber: 'KEY=secret',
          schemaVersion: -1,
          platform: TargetPlatform.android,
        ),
        logSink: output.add,
        clock: () => fixedTime,
      );

      await service.initialize();
      service.record(
        code: DiagnosticErrorCode.flutterFrameworkError,
        component: DiagnosticComponent.flutterFramework,
      );

      final event = jsonDecode(output.single) as Map<String, dynamic>;
      expect(event['app_version'], 'unknown');
      expect(event['build_number'], 'unknown');
      expect(event['schema_version'], 0);
    });

    test('bounds events buffered before metadata is available', () async {
      final output = <String>[];
      final service = DiagnosticsService(
        metadataLoader: () async => metadata(),
        logSink: output.add,
        clock: () => fixedTime,
        maxPendingEvents: 2,
      );

      for (var index = 0; index < 3; index++) {
        service.record(
          code: DiagnosticErrorCode.unhandledAsyncError,
          component: DiagnosticComponent.asyncRuntime,
        );
      }
      await service.initialize();

      expect(output, hasLength(2));
    });

    test('global handlers record codes without raw exception or stack text',
        () async {
      final previousFlutterHandler = FlutterError.onError;
      final previousPlatformHandler = PlatformDispatcher.instance.onError;
      addTearDown(() {
        FlutterError.onError = previousFlutterHandler;
        PlatformDispatcher.instance.onError = previousPlatformHandler;
      });

      final output = <String>[];
      final service = DiagnosticsService(
        metadataLoader: () async => metadata(),
        logSink: output.add,
        clock: () => fixedTime,
      );

      service.installGlobalHandlers();
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: StateError('PRIVATE_CASE_NAME'),
          stack: StackTrace.fromString('PRIVATE_DOCUMENT_PATH'),
        ),
      );
      final handled = PlatformDispatcher.instance.onError!(
        StateError('PLAINTEXT_KEY'),
        StackTrace.fromString('PRIVATE_DOCUMENT_PATH'),
      );

      await service.initialize();

      expect(handled, isTrue);
      expect(output, hasLength(2));
      final encoded = output.join('\n');
      expect(encoded, isNot(contains('PRIVATE_CASE_NAME')));
      expect(encoded, isNot(contains('PLAINTEXT_KEY')));
      expect(encoded, isNot(contains('PRIVATE_DOCUMENT_PATH')));
      expect(output.map((line) =>
          (jsonDecode(line) as Map<String, dynamic>)['error_code']), [
        'S09-003',
        'S09-004',
      ]);
    });
  });
}
