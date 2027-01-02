import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Copies a picked backup to a normal app-private file without materializing
/// the entire document in memory. Android SAF providers may expose bytes via a
/// stream even when they do not return a filesystem path.
class BackupRestoreFileService {
  BackupRestoreFileService({
    Directory? temporaryDirectory,
    this.maxBytes = defaultMaxBytes,
  }) : _temporaryDirectory = temporaryDirectory;

  static const int defaultMaxBytes = 128 * 1024 * 1024;

  final Directory? _temporaryDirectory;
  final int maxBytes;

  Future<File> stage(PlatformFile picked) async {
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be positive.');
    }
    if (picked.size > maxBytes) {
      throw const FormatException('बैकअप फ़ाइल 128 MiB सीमा से बड़ी है।');
    }

    final directory = _temporaryDirectory ?? await getTemporaryDirectory();
    await directory.create(recursive: true);
    final random = Random.secure();
    final suffix = List.generate(16, (_) => random.nextInt(256)
        .toRadixString(16).padLeft(2, '0')).join();
    final target = File(
      '${directory.path}/pairvi_restore_$suffix.pairvi',
    );

    IOSink? sink;
    var sinkClosed = false;
    var receivedBytes = 0;

    void writeChunk(List<int> chunk, IOSink output) {
      if (chunk.isEmpty) return;
      if (chunk.length > maxBytes - receivedBytes) {
        throw const FormatException('बैकअप फ़ाइल 128 MiB सीमा से बड़ी है।');
      }
      receivedBytes += chunk.length;
      output.add(chunk);
    }

    try {
      final output = target.openWrite(mode: FileMode.write);
      sink = output;
      final stream = picked.readStream;
      if (stream != null) {
        await for (final chunk in stream) {
          writeChunk(chunk, output);
          // Drain each chunk before requesting the next one.
          await output.flush();
        }
      } else {
        final sourcePath = picked.path;
        if (sourcePath == null || sourcePath.isEmpty) {
          throw const FormatException(
            'चुनी गई फ़ाइल से पढ़ने योग्य stream या path नहीं मिला।',
          );
        }
        final source = File(sourcePath);
        if (!await source.exists()) {
          throw const FormatException('चुनी गई backup फ़ाइल उपलब्ध नहीं है।');
        }
        final sourceLength = await source.length();
        if (sourceLength > maxBytes) {
          throw const FormatException('बैकअप फ़ाइल 128 MiB सीमा से बड़ी है।');
        }
        await for (final chunk in source.openRead()) {
          writeChunk(chunk, output);
          // Drain each chunk before requesting the next one.
          await output.flush();
        }
      }

      await output.flush();
      await output.close();
      sinkClosed = true;

      if (receivedBytes == 0) {
        throw const FormatException('चुनी गई backup फ़ाइल खाली है।');
      }
      if (picked.size > 0 && picked.size != receivedBytes) {
        throw const FormatException(
          'चुनी गई backup फ़ाइल पूरी तरह पढ़ी नहीं जा सकी।',
        );
      }
      return target;
    } catch (_) {
      if (sink != null && !sinkClosed) {
        try {
          await sink.close();
        } catch (_) {
          // Keep the original read/write error.
        }
      }
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {
        // Startup cleanup handles stale restore files after a process failure.
      }
      rethrow;
    }
  }
}
