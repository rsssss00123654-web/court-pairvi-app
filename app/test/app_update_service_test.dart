import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/app_update_service.dart';

Map<String, dynamic> validManifest({
  String version = '2.2.0',
  int buildNumber = 4,
  String? apkUrl,
  String sha256 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
}) {
  final tag = 'v$version';
  return {
    'version': version,
    'buildNumber': buildNumber,
    'tag': tag,
    'apkUrl': apkUrl ??
        'https://github.com/rsssss00123654-web/court-pairvi-app/releases/download/$tag/court-pairvi-register.apk',
    'sha256': sha256,
    'releaseNotes': 'सुरक्षा और स्थिरता सुधार।',
  };
}

void main() {
  test('installer retry rejects modified cached bytes before platform calls', () async {
    final directory = await Directory.systemTemp.createTemp('pairvi-apk-test');
    addTearDown(() => directory.delete(recursive: true));
    final apk = await File('${directory.path}/update.apk').writeAsBytes([1, 2, 3]);
    final release = AppUpdateRelease.fromJson(validManifest());
    await expectLater(AppUpdateService().launchInstaller(apk, release),
        throwsFormatException);
  });

  group('AppUpdateRelease manifest validation', () {
    test('accepts trusted release manifest', () {
      final release = AppUpdateRelease.fromJson(validManifest());
      expect(release.version, '2.2.0');
      expect(release.buildNumber, 4);
      expect(release.sha256, 'a' * 64);
    });

    test('rejects an APK URL outside the trusted GitHub release path', () {
      expect(
        () => AppUpdateRelease.fromJson(
          validManifest(apkUrl: 'https://example.com/fake.apk'),
        ),
        throwsFormatException,
      );
    });

    test('rejects nested asset paths', () {
      expect(() => AppUpdateRelease.fromJson(validManifest(
        apkUrl: 'https://github.com/rsssss00123654-web/court-pairvi-app/releases/download/v2.2.0/extra/court-pairvi-register.apk',
      )), throwsFormatException);
    });

    test('rejects a malformed SHA-256 digest', () {
      expect(
        () => AppUpdateRelease.fromJson(validManifest(sha256: 'not-a-digest')),
        throwsFormatException,
      );
    });

    test('rejects a tag which does not match the version', () {
      final manifest = validManifest()..['tag'] = 'v9.9.9';
      expect(
        () => AppUpdateRelease.fromJson(manifest),
        throwsFormatException,
      );
    });
  });

  group('AppUpdateRelease version comparison', () {
    final release = AppUpdateRelease.fromJson(validManifest());

    test('recognizes a newer semantic version', () {
      expect(
        release.isNewerThan(currentVersion: '2.1.9', currentBuildNumber: 3),
        isTrue,
      );
    });

    test('recognizes a higher build number for the same version', () {
      final build = AppUpdateRelease.fromJson(
        validManifest(version: '2.2.0', buildNumber: 5),
      );
      expect(
        build.isNewerThan(currentVersion: '2.2.0', currentBuildNumber: 4),
        isTrue,
      );
    });

    test('does not offer a newer name with a lower Android build number', () {
      expect(
        release.isNewerThan(currentVersion: '2.1.0', currentBuildNumber: 5),
        isFalse,
      );
    });

    test('does not offer the same or an older version', () {
      expect(
        release.isNewerThan(currentVersion: '2.2.0', currentBuildNumber: 4),
        isFalse,
      );
      expect(
        release.isNewerThan(currentVersion: '2.3.0', currentBuildNumber: 1),
        isFalse,
      );
    });
  });
}
