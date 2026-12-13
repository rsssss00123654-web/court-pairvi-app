import 'package:court_pairvi_register/utils/secure_settings.dart';

/// Use the real learning encoder/decoder without relying on an Android
/// platform channel inside a fake-clock Flutter widget test.
class TestDakLearningStore implements SecureValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}
