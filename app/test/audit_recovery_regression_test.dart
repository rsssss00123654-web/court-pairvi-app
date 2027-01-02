import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:court_pairvi_register/utils/portable_backup_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/services/register_profile.dart';
import 'package:court_pairvi_register/utils/dak_learning.dart';
import 'package:court_pairvi_register/utils/portable_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => RegisterProfile.active = RegisterProfile.legacy);
  test('CP-001/011 keys and asynchronous candidate work remain isolated', () async {
    final candidate = RegisterProfile.newId();
    expect(RegisterProfile.valid(candidate), isTrue);
    final original = RegisterProfile.secretKey('sqlcipher_key');
    await RegisterProfile.run(candidate, () async {
      await Future<void>.delayed(Duration.zero);
      expect(RegisterProfile.secretKey('sqlcipher_key'), contains(candidate));
      expect(RegisterProfile.secretKey('audit_hmac_key_v1'), contains(candidate));
      expect(RegisterProfile.secretKey('document_vault_tink_keyset_v1'), contains(candidate));
      expect(RegisterProfile.secretKey('provider_api_key'), 'provider_api_key');
    });
    expect(RegisterProfile.secretKey('sqlcipher_key'), original);
  });
  test('CP-001 publication is explicit; old pointer survives as evidence', () async {
    final directory = await Directory.systemTemp.createTemp('profile-test');
    addTearDown(() => directory.delete(recursive: true));
    final pointer = File('${directory.path}/active_register_v1');
    await pointer.writeAsString(RegisterProfile.legacy);
    final candidate = RegisterProfile.newId();
    await RegisterProfile.run(candidate, () async {
      expect(await pointer.readAsString(), RegisterProfile.legacy);
    });
    await RegisterProfile.publish(candidate, directory: directory);
    expect(RegisterProfile.active, RegisterProfile.legacy,
        reason: 'Publication must not switch underneath in-flight DB operations');
    expect(await File('${pointer.path}.previous').readAsString(), RegisterProfile.legacy);
    RegisterProfile.active = RegisterProfile.legacy;
    await RegisterProfile.load(directory: directory);
    expect(RegisterProfile.active, candidate);
    await pointer.writeAsString('../unsafe');
    await expectLater(RegisterProfile.load(directory: directory), throwsStateError);
    expect(RegisterProfile.active, candidate);
  });
  test('CP-017/018 portable generic rules exceed old 16K limit without truncation', () {
    final labels = <String, String>{};
    for (var i = 0; i < 256; i++) {
      final words = ['court','name','court','name','court','name','court','name','no'];
      var label = words.first;
      for (var j = 0; j < 8; j++) {
        label += ((i >> j) & 1) == 0 ? '.' : '_';
        label += words[j + 1];
      }
      labels['$label..'] = 'court_name';
    }
    final raw = jsonEncode({'other': labels});
    expect(raw.length, greaterThan(16000));
    expect(DakLearning.decode(raw).rules['other']!.length, 256);
    final safe = PortablePreferences.portableRules(DakLearning.storageKey, raw);
    expect(DakLearning.decode(safe).rules['other']!.length, 256);
    expect(PortablePreferences.valid(DakLearning.storageKey, safe), isTrue);
  });
  test('CP-018 legacy duplicate rule fields cannot migrate arbitrary aliases', () {
    final raw = jsonEncode({'other': {'court private person': 'court_name', 'court no': 'court_name'}});
    final safe = PortablePreferences.portableRules(DakLearning.storageKey, raw);
    expect(DakLearning.decode(safe).rules['other'], {'court no': 'court_name'});
  });
  test('CP-018 filtering an unsafe-only scope produces canonical empty rules', () {
    final safe = PortablePreferences.portableRules(DakLearning.storageKey,
        jsonEncode({'other': {'court private person': 'court_name'}}));
    expect(jsonDecode(safe), isEmpty);
    expect(PortablePreferences.valid(DakLearning.storageKey, safe), isTrue);
  });
  test('CP-020 newest verified export survives clock rollback', () {
    final olderA = File('/private/old-a.pairvi');
    final olderB = File('/private/old-b.pairvi');
    final verified = File('/private/new.pairvi');
    final backups = [olderA, olderB, verified];
    expect(PortableBackupService.backupsToPrune(backups, verified, 1), [olderA, olderB]);
    expect(PortableBackupService.backupsToPrune(backups, verified, 2), [olderB]);
    expect(PortableBackupService.backupsToPrune([olderA], verified, 1), isEmpty);
  });
  test('CP-020 reducing retention never deletes existing backups immediately', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('retention-test');
    addTearDown(() => directory.delete(recursive: true));
    final backups = await Directory('${directory.path}/court_pairvi_backups').create();
    for (var i = 0; i < 4; i++) {
      await File('${backups.path}/court-pairvi-$i.pairvi').writeAsString('retained-copy-$i');
    }
    final service = PortableBackupService(supportDirectory: directory);
    await service.setRetentionCount(1);
    expect(await service.retentionCount(), 1);
    expect(await service.localBackups(), hasLength(4));
  });

}
