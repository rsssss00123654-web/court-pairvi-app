import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../utils/secure_settings.dart';

/// Stores integer micro-units of one user-selected currency. A reservation is
/// charged immediately and remains charged after interruption or missing usage.
/// This ledger alone cannot bound a provider's bill: callers must prove that
/// the reserved amount covers every charge the request can generate.
class AiSpendingBudget {
  AiSpendingBudget({SecureValueStore? store}) : _store = store ?? SecureSettings.valueStore;
  final SecureValueStore _store;
  static const storageKey = 'ai_spending_budget_v1';
  static const _maximum = 1000000000000;
  static Future<void>? _tail;

  static Future<T> _locked<T>(Future<T> Function() action) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    if (previous != null) await previous;
    try { return await action(); } finally {
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }

  Future<Map<String, dynamic>> _load() async {
    final raw = await _store.read(storageKey);
    if (raw == null) return {'version': 1, 'daily': 0, 'monthly': 0,
      'lastDay': '', 'charges': <dynamic>[], 'pending': <String, dynamic>{}};
    if (raw.length > 1000000) throw const FormatException('Budget ledger too large');
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> || decoded['version'] != 1 ||
        !_validAmount(decoded['daily']) || !_validAmount(decoded['monthly']) ||
        decoded['lastDay'] is! String || decoded['charges'] is! List ||
        decoded['pending'] is! Map) throw const FormatException('Invalid budget ledger');
    final lastDay = decoded['lastDay'] as String;
    if (lastDay.isNotEmpty && !_validDay(lastDay)) throw const FormatException('Invalid budget day');
    for (final charge in decoded['charges'] as List) {
      if (charge is! Map || charge['day'] is! String || !_validDay(charge['day']) ||
          !_validAmount(charge['amount'])) throw const FormatException('Invalid budget charge');
    }
    for (final entry in (decoded['pending'] as Map).entries) {
      if (entry.key is! String || entry.value is! Map ||
          entry.value['day'] is! String || !_validDay(entry.value['day']) ||
          !_validAmount(entry.value['amount'])) throw const FormatException('Invalid reservation');
    }
    return decoded;
  }

  static bool _validAmount(Object? value) => value is int && value >= 0 && value <= _maximum;
  static bool _validDay(String day) {
    final date = DateTime.tryParse(day);
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) && date != null &&
        date.toIso8601String().substring(0, 10) == day;
  }
  static String _day(DateTime now) => now.toUtc().toIso8601String().substring(0, 10);
  Future<void> _save(Map<String, dynamic> data) async {
    final encoded = jsonEncode(data);
    if (encoded.length > 1000000) throw const FormatException('Budget ledger too large');
    await _store.write(storageKey, encoded);
  }

  /// Zero is a valid limit and is the fail-closed default.
  Future<void> setLimits({required int daily, required int monthly}) => _locked(() async {
    if (!_validAmount(daily) || !_validAmount(monthly)) throw ArgumentError('Invalid budget limit');
    final data = await _load();
    data['daily'] = daily;
    data['monthly'] = monthly;
    await _save(data);
  });

  Future<({int daily, int monthly})> limits() => _locked(() async {
    final data = await _load();
    return (daily: data['daily'] as int, monthly: data['monthly'] as int);
  });

  /// The caller supplies a proven upper bound, not an estimate. Atomicity is
  /// limited to callers in this Dart isolate and a single secure-store write.
  Future<String> reserve(int amount, {DateTime? now}) => _locked(() async {
    if (!_validAmount(amount)) throw ArgumentError('Invalid reservation');
    final data = await _load();
    final day = _day(now ?? DateTime.now());
    if ((data['lastDay'] as String).compareTo(day) > 0) throw StateError('Clock moved backwards');
    final charges = data['charges'] as List;
    var daily = 0, monthly = 0;
    for (final charge in charges) {
      final date = charge['day'] as String, cost = charge['amount'] as int;
      if (date == day) daily += cost;
      if (date.substring(0, 7) == day.substring(0, 7)) monthly += cost;
    }
    if (daily + amount > data['daily'] || monthly + amount > data['monthly']) {
      throw StateError('Spending limit exceeded');
    }
    final random = Random.secure();
    final id = List.generate(24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final pending = data['pending'] as Map;
    if (pending.containsKey(id)) throw StateError('Reservation collision');
    pending[id] = {'day': day, 'amount': amount};
    charges.add({'day': day, 'amount': amount, 'id': id});
    data['lastDay'] = day;
    await _save(data);
    return id;
  });

  /// A missing/ambiguous provider result must not call this method. An amount
  /// above the reservation is recorded in full so future requests fail closed.
  Future<void> reconcile(String id, int actualAmount) => _locked(() async {
    if (!_validAmount(actualAmount)) throw ArgumentError('Invalid actual cost');
    final data = await _load();
    final pending = data['pending'] as Map;
    final reservation = pending[id];
    if (reservation is! Map) throw StateError('Unknown reservation');
    final charges = data['charges'] as List;
    final matches = charges.where((charge) => charge['id'] == id).toList();
    if (matches.length != 1 || matches.single['day'] != reservation['day'] ||
        matches.single['amount'] != reservation['amount']) throw const FormatException('Invalid reservation ledger');
    matches.single['amount'] = actualAmount;
    pending.remove(id);
    await _save(data);
  });
}
