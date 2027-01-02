import 'dart:convert';
import 'update_transfer.dart';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:convert/convert.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AppUpdateRelease {
  const AppUpdateRelease({
    required this.version,
    required this.buildNumber,
    required this.tag,
    required this.apkUrl,
    required this.sha256,
    required this.releaseNotes,
  });

  final String version;
  final int buildNumber;
  final String tag;
  final Uri apkUrl;
  final String sha256;
  final String releaseNotes;

  factory AppUpdateRelease.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    final buildNumber = json['buildNumber'];
    final tag = json['tag'];
    final apkUrlRaw = json['apkUrl'];
    final digest = json['sha256'];
    final notes = json['releaseNotes'];

    if (version is! String ||
        !RegExp(r'^\d+(?:\.\d+){1,3}$').hasMatch(version) ||
        buildNumber is! int ||
        buildNumber < 1 ||
        tag != 'v$version' ||
        apkUrlRaw is! String ||
        digest is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest) ||
        notes is! String) {
      throw const FormatException('अपडेट manifest का प्रारूप अमान्य है।');
    }

    final apkUrl = Uri.tryParse(apkUrlRaw);
    final expectedPrefix =
        'https://github.com/rsssss00123654-web/court-pairvi-app/releases/download/$tag/';
    if (apkUrl == null ||
        apkUrl.scheme != 'https' ||
        apkUrl.host != 'github.com' ||
        apkUrl.toString() != '${expectedPrefix}court-pairvi-register.apk' ||
        apkUrl.hasQuery ||
        apkUrl.hasFragment) {
      throw const FormatException('अपडेट APK का डाउनलोड पता मान्य नहीं है।');
    }

    if (notes.length > 12000) {
      throw const FormatException('अपडेट विवरण बहुत बड़ा है।');
    }

    return AppUpdateRelease(
      version: version,
      buildNumber: buildNumber,
      tag: tag,
      apkUrl: apkUrl,
      sha256: digest.toLowerCase(),
      releaseNotes: notes,
    );
  }

  bool isNewerThan({
    required String currentVersion,
    required int currentBuildNumber,
  }) {
    final candidate = version.split('.').map(int.parse).toList();
    final installed = currentVersion.split('.').map(int.tryParse).toList();
    if (installed.any((part) => part == null)) {
      throw const FormatException('इंस्टॉल किए गए ऐप का version अमान्य है।');
    }

    final length = candidate.length > installed.length
        ? candidate.length
        : installed.length;
    for (var index = 0; index < length; index++) {
      final next = index < candidate.length ? candidate[index] : 0;
      final current = index < installed.length ? installed[index]! : 0;
      if (next != current) {
        return next > current && buildNumber > currentBuildNumber;
      }
    }
    return buildNumber > currentBuildNumber;
  }
}

class AppUpdateDownloadProgress {
  const AppUpdateDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  final int receivedBytes;
  final int totalBytes;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0).toDouble() : null;
}

enum AppUpdateInstallResult { installerOpened, permissionRequired }

class AppUpdateService {
  AppUpdateService({HttpClient? httpClient}) : _httpClient = httpClient;

  static const String _manifestUrl =
      'https://github.com/rsssss00123654-web/court-pairvi-app/releases/latest/download/latest.json';
  static const MethodChannel _installerChannel =
      MethodChannel('com.pairvi.register/app_update_installer');
  static const int _maxManifestBytes = 256 * 1024;
  static const int _maxApkBytes = 150 * 1024 * 1024;

  final HttpClient? _httpClient;

  Future<AppUpdateRelease?> checkForUpdate({UpdateCancellation? cancellation}) async {
    final transfer = UpdateTransfer(totalTimeout: const Duration(seconds: 60), cancellation: cancellation);
    HttpClientRequest? activeRequest;
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await transfer.wait(client.getUrl(Uri.parse(_manifestUrl)).then((request) {
        activeRequest = request;
        if (transfer.stopped) request.abort();
        return request;
      }));
      request.headers.set(HttpHeaders.userAgentHeader, 'CourtPairviRegister');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await transfer.wait(request.close());
      if (response.statusCode != HttpStatus.ok) {
        request.abort();
        throw HttpException(
          'अपडेट सर्वर ने HTTP ${response.statusCode} लौटाया।',
          uri: Uri.parse(_manifestUrl),
        );
      }

      final bytes = <int>[];
      await for (final chunk in transfer.read(response)) {
        if (bytes.length + chunk.length > _maxManifestBytes) {
          throw const FormatException('अपडेट manifest निर्धारित सीमा से बड़ा है।');
        }
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('अपडेट manifest पढ़ा नहीं जा सका।');
      }

      final release = AppUpdateRelease.fromJson(decoded);
      final installed = await PackageInfo.fromPlatform();
      final currentBuild = int.tryParse(installed.buildNumber) ?? 0;
      return release.isNewerThan(
        currentVersion: installed.version,
        currentBuildNumber: currentBuild,
      )
          ? release
          : null;
    } catch (_) {
      activeRequest?.abort();
      rethrow;
    } finally {
      if (_httpClient == null) client.close(force: true);
    }
  }

  Future<File> downloadAndVerify(
    AppUpdateRelease release, {
    void Function(AppUpdateDownloadProgress progress)? onProgress,
    UpdateCancellation? cancellation,
  }) async {
    final transfer = UpdateTransfer(cancellation: cancellation);
    HttpClientRequest? activeRequest;
    final temporaryDirectory = await getTemporaryDirectory();
    if (!RegExp(r'^[0-9]+(?:\.[0-9]+){1,3}$').hasMatch(release.version) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(release.sha256)) {
      throw const FormatException('अपडेट manifest का प्रारूप अमान्य है।');
    }
    final safeVersion = release.version.replaceAll('.', '_');
    final outputFile = File(
      p.join(temporaryDirectory.path, 'court-pairvi-update-$safeVersion-${release.buildNumber}-${release.sha256.substring(0, 16)}.apk'),
    );

    // Keep the current verified APK and recent active attempts for retries.
    // Reclaim stale versioned APKs and interrupted partial downloads.
    await _cleanupStaleUpdateApks(temporaryDirectory, keep: outputFile);

    final random = Random.secure();
    final attempt = List.generate(16, (_) => random.nextInt(256)
        .toRadixString(16).padLeft(2, '0')).join();
    final partialFile = File('${outputFile.path}.$attempt.part');
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);

    try {
      if (await partialFile.exists()) await partialFile.delete();
      final request = await transfer.wait(client.getUrl(release.apkUrl).then((request) {
        activeRequest = request;
        if (transfer.stopped) request.abort();
        return request;
      }));
      request.headers.set(HttpHeaders.userAgentHeader, 'CourtPairviRegister');
      final response = await transfer.wait(request.close());
      if (response.statusCode != HttpStatus.ok) {
        request.abort();
        throw HttpException('APK डाउनलोड नहीं हो सका (HTTP ${response.statusCode})।');
      }
      if (response.contentLength > _maxApkBytes) {
        request.abort();
        throw const FormatException('APK फ़ाइल निर्धारित आकार सीमा से बड़ी है।');
      }

      final digestSink = AccumulatorSink<Digest>();
      final digestInput = sha256.startChunkedConversion(digestSink);
      final output = await partialFile.open(mode: FileMode.write);
      var received = 0;
      var outputClosed = false;
      try {
        await for (final chunk in transfer.read(response)) {
          received += chunk.length;
          if (received > _maxApkBytes) {
            throw const FormatException('APK डाउनलोड आकार सीमा से अधिक है।');
          }
          digestInput.add(chunk);
          await output.writeFrom(chunk);
          onProgress?.call(
            AppUpdateDownloadProgress(
              receivedBytes: received,
              totalBytes: response.contentLength,
            ),
          );
        }
        await output.flush();
        await output.close();
        outputClosed = true;
      } finally {
        if (!outputClosed) {
          try {
            await output.close();
          } catch (_) {
            // Preserve the original download/write failure.
          }
        }
      }
      digestInput.close();

      if (transfer.stopped || received == 0 ||
          (response.contentLength >= 0 && received != response.contentLength) ||
          digestSink.events.single.toString() != release.sha256) {
        throw const FormatException(
          'डाउनलोड की गई APK का SHA-256 मेल नहीं खाता। सुरक्षा के लिए इंस्टॉलेशन रोका गया।',
        );
      }

      // The completed SHA-verified file replaces the same release atomically.
      // Never delete the existing verified copy before promoting the new one.
      return await partialFile.rename(outputFile.path);
    } catch (_) {
      activeRequest?.abort();
      if (await partialFile.exists()) {
        try {
          await partialFile.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (_httpClient == null) client.close(force: true);
    }
  }

  Future<void> _cleanupStaleUpdateApks(
    Directory directory, {
    required File keep,
  }) async {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.startsWith('court-pairvi-update-') ||
          (!name.endsWith('.apk') && !name.endsWith('.part')) ||
          p.equals(entity.path, keep.path)) {
        continue;
      }
      try {
        // A different screen/session may still be downloading or installing.
        // Do not delete active/recent cache files.
        if (DateTime.now().difference(await entity.lastModified()) < const Duration(days: 1)) continue;
        await entity.delete();
      } on FileSystemException {
        // A stale cache file must not prevent checking or downloading updates.
      }
    }
  }

  Future<AppUpdateInstallResult> launchInstaller(File apk, AppUpdateRelease release) async {
    if (!await apk.exists() ||
        !apk.path.toLowerCase().endsWith('.apk') ||
        await apk.length() == 0 ||
        await apk.length() > _maxApkBytes) {
      throw const FileSystemException('सत्यापित APK फ़ाइल उपलब्ध नहीं है।');
    }

    // Installation can be retried after returning from Android settings.
    // Re-authenticate the actual cached bytes before every installer request.
    final currentDigest = await sha256.bind(apk.openRead(0, _maxApkBytes + 1)).first;
    if (currentDigest.toString() != release.sha256) {
      throw const FormatException('APK का SHA-256 बदल गया है। अपडेट फिर डाउनलोड करें।');
    }
    final allowed = await _installerChannel.invokeMethod<bool>(
          'canRequestPackageInstalls',
        ) ??
        false;
    if (!allowed) {
      await _installerChannel.invokeMethod<void>('openInstallPermissionSettings');
      return AppUpdateInstallResult.permissionRequired;
    }

    await _installerChannel.invokeMethod<void>(
      'installApk',
      {'path': apk.path},
    );
    return AppUpdateInstallResult.installerOpened;
  }
}
