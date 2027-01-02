import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A register generation owns its DB, vault and three protected keys. The
/// legacy generation keeps the original paths/keys. Publication is one rename;
/// neither a failed restore nor process death replaces the previous register.
class RegisterProfile {
  static const legacy = 'legacy';
  static String active = legacy;
  static String get current => Zone.current[#registerProfile] as String? ?? active;
  static bool valid(String id) => id == legacy || RegExp(r'^[a-f0-9]{32}$').hasMatch(id);
  static String newId() => List.generate(16, (_) => Random.secure().nextInt(256)
      .toRadixString(16).padLeft(2, '0')).join();
  static T run<T>(String id, T Function() body) {
    if (!valid(id)) throw ArgumentError('Invalid register generation');
    return runZoned(body, zoneValues: {#registerProfile: id});
  }
  static Future<File> _pointer([Directory? directory]) async => File(p.join(
      (directory ?? await getApplicationSupportDirectory()).path, 'active_register_v1'));
  static Future<void> load({Directory? directory}) async {
    final file = await _pointer(directory);
    if (!await file.exists()) { active = legacy; return; }
    final id = (await file.readAsString()).trim();
    if (!valid(id)) throw StateError('Register recovery selection is invalid');
    active = id;
  }
  static Future<void> publish(String id, {Directory? directory}) async {
    if (!valid(id) || id == legacy) throw ArgumentError('Invalid recovery generation');
    final file = await _pointer(directory);
    // Keep the previous selection as recovery evidence, including a damaged
    // pointer. The existing DB, keys and vault are never renamed or deleted.
    if (await file.exists()) await file.copy('${file.path}.previous');
    final staged = File('${file.path}.pending');
    await staged.writeAsString(id, flush: true);
    await staged.rename(file.path);
    // The current isolate keeps its original generation. Adoption happens on
    // next startup, after all old widgets/in-flight operations have ended.
  }
  static String secretKey(String key) => current == legacy || !const {
    'sqlcipher_key', 'audit_hmac_key_v1', 'document_vault_tink_keyset_v1',
    'encrypted_database_initialized',
  }.contains(key) ? key : 'register_${current}_$key';
}
