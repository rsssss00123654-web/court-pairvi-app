import 'dart:io';

import 'package:court_pairvi_register/utils/ocr_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('startup removes interrupted OCR copies but not unrelated files', () async {
    final root = await Directory.systemTemp.createTemp('ocr-cleanup-test-');
    try {
      final owned = [
        for (final prefix in ['court-ocr-', 'court-ocr-review-', 'pairvi-ocr-evidence-'])
          await root.createTemp(prefix),
      ];
      for (final directory in owned) {
        await File('${directory.path}/source.pdf').writeAsString('synthetic');
      }
      final unrelated = await Directory('${root.path}/court-ocr-user-file').create();
      final userFile = await File('${root.path}/court-ocr-keep.pdf').writeAsString('keep');
      await OcrHelper.cleanupInterruptedWork(temporaryDirectory: root);
      for (final directory in owned) {
        expect(await directory.exists(), isFalse);
      }
      expect(await unrelated.exists(), isTrue);
      expect(await userFile.readAsString(), 'keep');
    } finally {
      await root.delete(recursive: true);
    }
  });
}
