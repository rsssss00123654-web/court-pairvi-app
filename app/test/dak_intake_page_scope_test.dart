import 'package:flutter_test/flutter_test.dart';
import '../lib/models/dak_intake.dart';

void main() {
  test('retained PDF maps assigned original pages to local positions only', () {
    const source = DakIntakeSource(
      id: 1, batchId: 1, name: 'letter.pdf', filePath: 'vault',
      fileType: 'pdf', vaultId: 'v', mimeType: 'application/pdf',
      originalPages: [2, 5, 8], fingerprint: 'f',
    );
    expect(source.localPagesFor([5, 8]), [2, 3]);
    expect(source.localPagesFor([2]), [1]);
    expect(source.localPagesFor([1, 5]), isEmpty);
    expect(source.localPagesFor([]), isEmpty);
  });
}
