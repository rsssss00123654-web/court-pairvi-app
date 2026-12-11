import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:convert/convert.dart' show AccumulatorSink;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'ocr_image_tools.dart';

enum HtrScript { devanagari, latin }

typedef HtrProgress = void Function(int completed, int total);

class HtrModelPack {
  const HtrModelPack({
    required this.script,
    required this.recognizerPath,
    required this.charsetPath,
    required this.detectorPath,
  });

  final HtrScript script;
  final String recognizerPath;
  final String charsetPath;
  final String detectorPath;
}

/// Optional, pinned, on-device HTR models. The app downloads only after the
/// operator asks; case photos and recognized text are never sent to the host.
class HandwritingHtrService {
  HandwritingHtrService._();

  static const revision = '6309f00ad7b6c247f38fdeed9322b3b94b2c161d';
  static const _baseUrl =
      'https://huggingface.co/wycliffeassociates/docscanner-ocr/resolve/$revision/';
  static const _detectorSha =
      '0c5eeee2f49f63ef01626bf3cd149bab5d2e51b820a096abf916ff11771d51e5';
  static const _devanagariSha =
      'a3d5b5fa34fa3dfc9f3790ee5a28da697ea08b0043d25080d19bf1b9517fa56c';
  static const _latinSha =
      '4078550da8485aaef1aac6fcb7078ff829150b3297b4ec0bee004127558ea887';
  static const _maxImageBytes = 20 * 1024 * 1024;
  static const _maxModelBytes = 90 * 1024 * 1024;

  static String get downloadSizeLabel => 'हिंदी लगभग 13 MB · English लगभग 82 MB';

  static Future<Directory> _root(HtrScript script) async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'handwriting-htr', revision, script.name));
  }

  static String _recognizerRelativePath(HtrScript script) => switch (script) {
        HtrScript.devanagari => 'devanagari/rec_model.onnx',
        HtrScript.latin => 'ppocrv6/rec_model.onnx',
      };

  static String _charsetRelativePath(HtrScript script) => switch (script) {
        HtrScript.devanagari => 'devanagari/charset.json',
        HtrScript.latin => 'ppocrv6/charset.json',
      };

  static String _recognizerSha(HtrScript script) => switch (script) {
        HtrScript.devanagari => _devanagariSha,
        HtrScript.latin => _latinSha,
      };

  static Future<bool> isInstalled(HtrScript script) async {
    try {
      await _installedPack(script);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<HtrModelPack> _installedPack(HtrScript script) async {
    final root = await _root(script);
    final detector = File(p.join(root.path, 'detector/det_model.onnx'));
    final recognizer = File(p.join(root.path, _recognizerRelativePath(script)));
    final charset = File(p.join(root.path, _charsetRelativePath(script)));
    if (!await detector.exists() || !await recognizer.exists() ||
        !await charset.exists()) {
      throw const HtrModelUnavailable();
    }
    if (await _sha256(detector) != _detectorSha ||
        await _sha256(recognizer) != _recognizerSha(script)) {
      throw const HtrModelUnavailable();
    }
    final decoded = jsonDecode(await charset.readAsString());
    if (decoded is! List || decoded.length < 100 || decoded.length > 10000 ||
        decoded.any((item) => item is! String)) {
      throw const HtrModelUnavailable();
    }
    return HtrModelPack(
      script: script,
      detectorPath: detector.path,
      recognizerPath: recognizer.path,
      charsetPath: charset.path,
    );
  }

  static Future<void> download(
    HtrScript script, {
    void Function(int completedBytes, int totalBytes)? onProgress,
  }) async {
    final root = await _root(script);
    await root.parent.create(recursive: true);
    final staging = await root.parent.createTemp('.htr-download-');
    final recognizerRelative = _recognizerRelativePath(script);
    final charsetRelative = _charsetRelativePath(script);
    final totalBytes = script == HtrScript.devanagari
        ? 13 * 1024 * 1024
        : 82 * 1024 * 1024;
    var completed = 0;
    try {
      await _downloadFile(
        staging,
        'detector/det_model.onnx',
        expectedSha: _detectorSha,
        maxBytes: 7 * 1024 * 1024,
        onBytes: (count) {
          completed = count;
          onProgress?.call(completed, totalBytes);
        },
      );
      completed += 4 * 1024 * 1024;
      onProgress?.call(completed, totalBytes);
      await _downloadFile(
        staging,
        recognizerRelative,
        expectedSha: _recognizerSha(script),
        maxBytes: _maxModelBytes,
        onBytes: (count) {
          onProgress?.call(completed + count, totalBytes);
        },
      );
      final charsetFile = await _downloadFile(
        staging,
        charsetRelative,
        maxBytes: 256 * 1024,
      );
      final charset = jsonDecode(await charsetFile.readAsString());
      if (charset is! List || charset.length < 100 || charset.length > 10000 ||
          charset.any((item) => item is! String)) {
        throw const FormatException('Invalid HTR charset');
      }
      final manifest = File(p.join(staging.path, 'model.json'));
      await manifest.writeAsString(jsonEncode({
        'repository': 'wycliffeassociates/docscanner-ocr',
        'revision': revision,
        'license': 'Apache-2.0',
        'script': script.name,
        'detector_sha256': _detectorSha,
        'recognizer_sha256': _recognizerSha(script),
      }));
      if (await root.exists()) await root.delete(recursive: true);
      await staging.rename(root.path);
      await _installedPack(script);
      onProgress?.call(totalBytes, totalBytes);
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
  }

  static Future<File> _downloadFile(
    Directory staging,
    String relativePath, {
    String? expectedSha,
    required int maxBytes,
    void Function(int bytes)? onBytes,
  }) async {
    final url = Uri.parse('$_baseUrl$relativePath');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    final file = File(p.join(staging.path, relativePath));
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    try {
      final request = await client.getUrl(url).timeout(const Duration(seconds: 30));
      request.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
      final response = await request.close().timeout(const Duration(minutes: 3));
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > maxBytes) {
        throw HttpException('HTR model download rejected (${response.statusCode})');
      }
      final digestSink = AccumulatorSink<Digest>();
      final digestInput = sha256.startChunkedConversion(digestSink);
      final sink = part.openWrite();
      var count = 0;
      await for (final chunk in response) {
        count += chunk.length;
        if (count > maxBytes) throw const HtrModelTooLarge();
        digestInput.add(chunk);
        sink.add(chunk);
        onBytes?.call(count);
      }
      await sink.flush();
      await sink.close();
      digestInput.close();
      if (response.contentLength >= 0 && count != response.contentLength) {
        throw const HttpException('Incomplete HTR model download');
      }
      if (expectedSha != null && digestSink.events.single.toString() != expectedSha) {
        throw const FormatException('HTR model checksum mismatch');
      }
      await part.rename(file.path);
      return file;
    } finally {
      client.close(force: true);
      if (await part.exists()) await part.delete();
    }
  }

  static Future<String> _sha256(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  static Future<void> remove(HtrScript script) async {
    final root = await _root(script);
    if (await root.exists()) await root.delete(recursive: true);
  }

  static Future<String> recognizeFile(
    String imagePath,
    HtrScript script, {
    HtrProgress? onProgress,
  }) async {
    if (await File(imagePath).length() > _maxImageBytes) {
      throw const HtrModelTooLarge();
    }
    final pack = await _installedPack(script);
    final charset = (jsonDecode(await File(pack.charsetPath).readAsString()) as List)
        .cast<String>();
    final image = await OcrImageTools.decode(await File(imagePath).readAsBytes());
    try {
      final regions = await _detectLines(image, pack.detectorPath);
      final lines = <String>[];
      final recognizer = OnnxRuntime();
      final options = OrtSessionOptions(
        intraOpNumThreads: 2,
        interOpNumThreads: 1,
        providers: [OrtProvider.CPU],
        useArena: false,
      );
      final session = await recognizer.createSession(
        pack.recognizerPath,
        options: options,
      );
      try {
        for (var index = 0; index < regions.length; index++) {
          final tensor = await _lineTensor(image, regions[index]);
          final input = await OrtValue.fromList(tensor.values, tensor.shape);
          Map<String, OrtValue> outputs = {};
          try {
            outputs = await session.run({session.inputNames.first: input});
            final output = outputs[session.outputNames.first]!;
            final shape = output.shape;
            if (shape.length != 3 || shape[0] != 1 ||
                shape[2] != charset.length + 2) {
              throw const FormatException('Unexpected HTR model output');
            }
            lines.add(_decodeCtc(
              (await output.asFlattenedList()).cast<num>(),
              shape[1],
              shape[2],
              charset,
            ));
          } finally {
            await input.dispose();
            for (final output in outputs.values) {
              await output.dispose();
            }
          }
          onProgress?.call(index + 1, regions.length);
        }
      } finally {
        await session.close();
      }
      return lines.where((line) => line.trim().isNotEmpty).join('\n');
    } finally {
      image.dispose();
    }
  }

  static String _decodeCtc(
    List<num> logits,
    int steps,
    int classes,
    List<String> charset,
  ) {
    final output = StringBuffer();
    int? previous;
    for (var step = 0; step < steps; step++) {
      var best = 0;
      var score = double.negativeInfinity;
      final offset = step * classes;
      for (var index = 0; index < classes; index++) {
        final value = logits[offset + index].toDouble();
        if (value > score) {
          score = value;
          best = index;
        }
      }
      if (best != previous && best != 0) {
        if (best == classes - 1) {
          output.write(' ');
        } else if (best - 1 < charset.length) {
          output.write(charset[best - 1]);
        }
      }
      previous = best;
    }
    return output.toString().trim();
  }

  static Future<List<_HtrBox>> _detectLines(ui.Image image, String modelPath) async {
    final longSide = math.max(image.width, image.height);
    final scale = math.min(1.0, 960 / longSide);
    final width = math.max(32, ((image.width * scale).floor() ~/ 32) * 32).toInt();
    final height = math.max(32, ((image.height * scale).floor() ~/ 32) * 32).toInt();
    final rgba = await _resizedRgba(image, width, height);
    final values = Float32List(3 * width * height);
    for (var pixel = 0; pixel < width * height; pixel++) {
      final offset = pixel * 4;
      final blue = rgba[offset + 2] / 255.0;
      final green = rgba[offset + 1] / 255.0;
      final red = rgba[offset] / 255.0;
      values[pixel] = (blue - 0.485) / 0.229;
      values[width * height + pixel] = (green - 0.456) / 0.224;
      values[2 * width * height + pixel] = (red - 0.406) / 0.225;
    }
    final runtime = OnnxRuntime();
    final session = await runtime.createSession(
      modelPath,
      options: OrtSessionOptions(
        intraOpNumThreads: 2,
        interOpNumThreads: 1,
        providers: [OrtProvider.CPU],
        useArena: false,
      ),
    );
    try {
      final input = await OrtValue.fromList(values, [1, 3, height, width]);
      Map<String, OrtValue> outputs = {};
      try {
        outputs = await session.run({session.inputNames.first: input});
        final output = outputs[session.outputNames.first]!;
        final shape = output.shape;
        if (shape.length != 4 || shape[0] != 1 || shape[1] != 1) {
          throw const FormatException('Unexpected HTR detector output');
        }
        final mapHeight = shape[2];
        final mapWidth = shape[3];
        final map = (await output.asFlattenedList()).cast<num>();
        if (map.length != mapHeight * mapWidth) {
          throw const FormatException('Invalid HTR detector map');
        }
        return _components(
          map,
          mapWidth,
          mapHeight,
          image.width / mapWidth,
          image.height / mapHeight,
          image.width,
          image.height,
        );
      } finally {
        await input.dispose();
        for (final output in outputs.values) {
          await output.dispose();
        }
      }
    } finally {
      await session.close();
    }
  }

  static List<_HtrBox> _components(
    List<num> probability,
    int width,
    int height,
    double scaleX,
    double scaleY,
    int imageWidth,
    int imageHeight,
  ) {
    final visited = Uint8List(width * height);
    final queue = <int>[];
    final boxes = <_HtrBox>[];
    for (var start = 0; start < probability.length; start++) {
      if (visited[start] != 0 || probability[start] < 0.30) continue;
      queue
        ..clear()
        ..add(start);
      visited[start] = 1;
      var head = 0;
      var left = start % width;
      var right = left;
      var top = start ~/ width;
      var bottom = top;
      var area = 0;
      while (head < queue.length) {
        final current = queue[head++];
        final x = current % width;
        final y = current ~/ width;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
        area++;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            final nx = x + dx;
            final ny = y + dy;
            if (nx < 0 || nx >= width || ny < 0 || ny >= height) continue;
            final next = ny * width + nx;
            if (visited[next] == 0 && probability[next] >= 0.30) {
              visited[next] = 1;
              queue.add(next);
            }
          }
        }
      }
      final boxWidth = right - left + 1;
      final boxHeight = bottom - top + 1;
      if (area < 8 || boxWidth < 4 || boxHeight < 2) continue;
      final padX = math.max(2, boxHeight ~/ 4);
      final padY = math.max(2, boxHeight ~/ 3);
      boxes.add(_HtrBox(
        ((left - padX).clamp(0, width - 1) * scaleX).toDouble(),
        ((top - padY).clamp(0, height - 1) * scaleY).toDouble(),
        ((right + padX + 1).clamp(1, width) * scaleX).toDouble(),
        ((bottom + padY + 1).clamp(1, height) * scaleY).toDouble(),
      ).clampTo(imageWidth, imageHeight));
    }
    boxes.sort((a, b) => a.top == b.top ? a.left.compareTo(b.left) : a.top.compareTo(b.top));
    final merged = <_HtrBox>[];
    for (final box in boxes) {
      if (merged.isEmpty) {
        merged.add(box);
        continue;
      }
      final last = merged.last;
      final verticalOverlap = math.min(last.bottom, box.bottom) - math.max(last.top, box.top);
      final lineHeight = math.max(last.height, box.height);
      if (verticalOverlap >= lineHeight * 0.35 &&
          box.left <= last.right + lineHeight * 1.6) {
        merged[merged.length - 1] = _HtrBox(
          math.min(last.left, box.left).toDouble(),
          math.min(last.top, box.top).toDouble(),
          math.max(last.right, box.right).toDouble(),
          math.max(last.bottom, box.bottom).toDouble(),
        );
      } else {
        merged.add(box);
      }
    }
    return merged.take(200).toList(growable: false);
  }

  static Future<Uint8List> _resizedRgba(ui.Image image, int width, int height) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint(),
    );
    final resized = await recorder.endRecording().toImage(width, height);
    try {
      return (await resized.toByteData(format: ui.ImageByteFormat.rawRgba))!
          .buffer.asUint8List();
    } finally {
      resized.dispose();
    }
  }

  static Future<({Float32List values, List<int> shape})> _lineTensor(
    ui.Image image,
    _HtrBox box,
  ) async {
    final left = box.left.clamp(0, image.width - 1.0).toDouble();
    final top = box.top.clamp(0, image.height - 1.0).toDouble();
    final right = box.right.clamp(left + 1, image.width.toDouble()).toDouble();
    final bottom = box.bottom.clamp(top + 1, image.height.toDouble()).toDouble();
    final sourceWidth = right - left;
    final sourceHeight = bottom - top;
    final scaledWidth = math.max(32, (48 * sourceWidth / sourceHeight).ceil()).toInt();
    final width = math.min(2048, ((scaledWidth + 31) ~/ 32) * 32).toInt();
    final contentWidth = math.min(width, scaledWidth);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xFF808080), ui.BlendMode.src);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTRB(left, top, right, bottom),
      ui.Rect.fromLTWH(0, 0, contentWidth.toDouble(), 48),
      ui.Paint(),
    );
    final line = await recorder.endRecording().toImage(width, 48);
    try {
      final rgba = (await line.toByteData(format: ui.ImageByteFormat.rawRgba))!
          .buffer.asUint8List();
      final values = Float32List(3 * width * 48);
      for (var y = 0; y < 48; y++) {
        for (var x = 0; x < width; x++) {
          final offset = (y * width + x) * 4;
          final pixel = rgba[offset] / 255.0;
          final green = rgba[offset + 1] / 255.0;
          final blue = rgba[offset + 2] / 255.0;
          final position = y * width + x;
          values[position] = (pixel - 0.5) / 0.5;
          values[48 * width + position] = (green - 0.5) / 0.5;
          values[2 * 48 * width + position] = (blue - 0.5) / 0.5;
        }
      }
      return (values: values, shape: [1, 3, 48, width]);
    } finally {
      line.dispose();
    }
  }
}

class _HtrBox {
  const _HtrBox(this.left, this.top, this.right, this.bottom);
  final double left, top, right, bottom;
  double get width => right - left;
  double get height => bottom - top;

  _HtrBox clampTo(int width, int height) => _HtrBox(
        left.clamp(0, width.toDouble()).toDouble(),
        top.clamp(0, height.toDouble()).toDouble(),
        right.clamp(0, width.toDouble()).toDouble(),
        bottom.clamp(0, height.toDouble()).toDouble(),
      );
}

class HtrModelUnavailable implements Exception {
  const HtrModelUnavailable();
}

class HtrModelTooLarge implements Exception {
  const HtrModelTooLarge();
}
