import 'dart:async';
import 'dart:convert';

import '../utils/secure_settings.dart';
import 'universal_ai_gateway.dart';

/// Bounded metadata only: no API key, prompt, document or response content.
class UniversalAiUsageEntry {
  const UniversalAiUsageEntry({required this.providerId, required this.modelId,
    required this.credentialSlotId, required this.requests, required this.successes,
    required this.failures, required this.totalLatencyMs, this.inputTokens = 0,
    this.outputTokens = 0, this.tokenizedRequests = 0, this.requestLimit,
    this.requestsRemaining, this.tokenLimit, this.tokensRemaining, this.quotaObservedAtUtc,
    this.reviewedFields = 0, this.acceptedFields = 0});
  final String providerId, modelId, credentialSlotId;
  final int requests, successes, failures, totalLatencyMs;
  final int inputTokens, outputTokens, tokenizedRequests;
  final int? requestLimit, requestsRemaining, tokenLimit, tokensRemaining;
  final String? quotaObservedAtUtc;
  /// Counts explicit review selections only; no field values are retained.
  final int reviewedFields, acceptedFields;
  double get averageLatencyMs => requests == 0 ? 0 : totalLatencyMs / requests;
  /// Share of responses that passed the app's local structured/evidence
  /// decoder. It is not an end-user correction rate or a truth probability.
  int get validatedResponsePercent => requests == 0 ? 0 : (successes * 100 / requests).round();
  int get reviewAcceptancePercent => reviewedFields == 0 ? 0
      : (acceptedFields * 100 / reviewedFields).round();
  String get key => jsonEncode([providerId, modelId, credentialSlotId]);
  Map<String, Object?> toJson() => {'providerId': providerId, 'modelId': modelId,
    'credentialSlotId': credentialSlotId, 'requests': requests, 'successes': successes,
    'failures': failures, 'totalLatencyMs': totalLatencyMs, 'inputTokens': inputTokens,
    'outputTokens': outputTokens, 'tokenizedRequests': tokenizedRequests,
    'requestLimit': requestLimit, 'requestsRemaining': requestsRemaining,
    'tokenLimit': tokenLimit, 'tokensRemaining': tokensRemaining,
    'quotaObservedAtUtc': quotaObservedAtUtc, 'reviewedFields': reviewedFields,
    'acceptedFields': acceptedFields};

  static UniversalAiUsageEntry fromJson(Object? raw) {
    if (raw is! Map || !const {7, 10, 15, 17}.contains(raw.length) || raw['providerId'] is! String ||
        raw['modelId'] is! String || raw['credentialSlotId'] is! String ||
        raw['requests'] is! int || raw['successes'] is! int || raw['failures'] is! int ||
        raw['totalLatencyMs'] is! int || (raw.length >= 10 &&
          (raw['inputTokens'] is! int || raw['outputTokens'] is! int ||
           raw['tokenizedRequests'] is! int)) || ((raw.length == 15 || raw.length == 17) &&
          ([raw['requestLimit'], raw['requestsRemaining'], raw['tokenLimit'], raw['tokensRemaining']]
            .any((value) => value != null && value is! int) ||
           (raw['quotaObservedAtUtc'] != null && raw['quotaObservedAtUtc'] is! String))) ||
        (raw.length == 17 && (raw['reviewedFields'] is! int || raw['acceptedFields'] is! int))) {
      throw const FormatException('Invalid usage');
    }
    final provider = raw['providerId'] as String, model = raw['modelId'] as String;
    final slot = raw['credentialSlotId'] as String;
    final requests = raw['requests'] as int, successes = raw['successes'] as int;
    final failures = raw['failures'] as int, latency = raw['totalLatencyMs'] as int;
    final inputTokens = raw['inputTokens'] as int? ?? 0;
    final outputTokens = raw['outputTokens'] as int? ?? 0;
    final tokenizedRequests = raw['tokenizedRequests'] as int? ?? 0;
    final requestLimit = raw['requestLimit'] as int?;
    final requestsRemaining = raw['requestsRemaining'] as int?;
    final tokenLimit = raw['tokenLimit'] as int?;
    final tokensRemaining = raw['tokensRemaining'] as int?;
    final quotaObservedAtUtc = raw['quotaObservedAtUtc'] as String?;
    final reviewedFields = raw['reviewedFields'] as int? ?? 0;
    final acceptedFields = raw['acceptedFields'] as int? ?? 0;
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(provider) ||
        !RegExp(r'^[a-zA-Z0-9_@./:+-]{1,200}$').hasMatch(model) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(slot) || requests < 0 ||
        successes < 0 || failures < 0 || latency < 0 || successes + failures != requests ||
        inputTokens < 0 || outputTokens < 0 || tokenizedRequests < 0 || tokenizedRequests > requests ||
        [requestLimit, requestsRemaining, tokenLimit, tokensRemaining]
          .any((value) => value != null && (value < 0 || value > 1000000000000)) ||
        (requestLimit != null && requestsRemaining != null && requestsRemaining > requestLimit) ||
        (tokenLimit != null && tokensRemaining != null && tokensRemaining > tokenLimit) ||
        (quotaObservedAtUtc != null && DateTime.tryParse(quotaObservedAtUtc) == null) ||
        reviewedFields < 0 || acceptedFields < 0 || acceptedFields > reviewedFields ||
        reviewedFields > 1000000000 ||
        requests > 1000000000 || latency > 9000000000000000 ||
        inputTokens > 9000000000000000 || outputTokens > 9000000000000000) {
      throw const FormatException('Invalid usage');
    }
    return UniversalAiUsageEntry(providerId: provider, modelId: model, credentialSlotId: slot,
      requests: requests, successes: successes, failures: failures, totalLatencyMs: latency,
      inputTokens: inputTokens, outputTokens: outputTokens, tokenizedRequests: tokenizedRequests,
      requestLimit: requestLimit, requestsRemaining: requestsRemaining, tokenLimit: tokenLimit,
      tokensRemaining: tokensRemaining, quotaObservedAtUtc: quotaObservedAtUtc,
      reviewedFields: reviewedFields, acceptedFields: acceptedFields);
  }
}

/// Serializes updates in this isolate. Interrupted requests may be absent;
/// these counters are not billing records or a monetary spending limit.
class UniversalAiUsage {
  UniversalAiUsage({this.store});
  final UniversalAiVaultStore? store;
  static const _key = 'universal_ai_usage_v1';
  static const _maxBytes = 1000000;
  static Future<void>? _tail;
  Future<String?> _read() => store?.read(_key) ?? SecureSettings.read(_key);
  Future<void> _write(String value) => store?.write(_key, value) ?? SecureSettings.write(_key, value);

  Future<List<UniversalAiUsageEntry>> read() async {
    final json = await _read();
    if (json == null) return const [];
    if (utf8.encode(json).length > _maxBytes) throw const FormatException('Usage too large');
    final raw = jsonDecode(json);
    if (raw is! Map || raw.length != 2 || raw['version'] != 1 || raw['stats'] is! List) {
      throw const FormatException('Invalid usage');
    }
    final entries = <UniversalAiUsageEntry>[];
    final seen = <String>{};
    for (final item in raw['stats'] as List) {
      final entry = UniversalAiUsageEntry.fromJson(item);
      if (!seen.add(entry.key)) throw const FormatException('Duplicate usage');
      entries.add(entry);
    }
    return List.unmodifiable(entries);
  }

  Future<void> record(UniversalAiTarget target, {required bool success, required Duration latency,
      UniversalAiTokenUsage? tokens, UniversalAiQuotaSnapshot? quota}) async {
    final previous = _tail;
    final complete = Completer<void>();
    _tail = complete.future;
    if (previous != null) await previous;
    try {
      final entries = (await read().timeout(const Duration(seconds: 2))).toList();
      final index = entries.indexWhere((item) => item.key == target.key);
      final old = index < 0 ? UniversalAiUsageEntry(providerId: target.providerId,
        modelId: target.modelId, credentialSlotId: target.credentialSlotId,
        requests: 0, successes: 0, failures: 0, totalLatencyMs: 0) : entries[index];
      int addBounded(int current, int increment) =>
          current > 9000000000000000 - increment ? 9000000000000000 : current + increment;
      final next = UniversalAiUsageEntry(providerId: old.providerId, modelId: old.modelId,
        credentialSlotId: old.credentialSlotId, requests: old.requests + 1,
        successes: old.successes + (success ? 1 : 0), failures: old.failures + (success ? 0 : 1),
        totalLatencyMs: old.totalLatencyMs + latency.inMilliseconds.clamp(0, 3600000).toInt(),
        inputTokens: addBounded(old.inputTokens, tokens?.inputTokens ?? 0),
        outputTokens: addBounded(old.outputTokens, tokens?.outputTokens ?? 0),
        tokenizedRequests: old.tokenizedRequests + (tokens == null ? 0 : 1),
        requestLimit: quota == null ? old.requestLimit : quota.requestLimit,
        requestsRemaining: quota == null ? old.requestsRemaining : quota.requestsRemaining,
        tokenLimit: quota == null ? old.tokenLimit : quota.tokenLimit,
        tokensRemaining: quota == null ? old.tokensRemaining : quota.tokensRemaining,
        quotaObservedAtUtc: quota == null ? old.quotaObservedAtUtc :
          DateTime.now().toUtc().toIso8601String(),
        reviewedFields: old.reviewedFields, acceptedFields: old.acceptedFields);
      UniversalAiUsageEntry.fromJson(next.toJson());
      if (index < 0) { entries.add(next); } else { entries[index] = next; }
      final json = jsonEncode({'version': 1, 'stats': entries.map((item) => item.toJson()).toList()});
      if (utf8.encode(json).length > _maxBytes) throw const FormatException('Usage too large');
      await _write(json).timeout(const Duration(seconds: 2));
    } finally {
      complete.complete();
      if (identical(_tail, complete.future)) _tail = null;
    }
  }

  /// Persists provider/model-linked user review totals without retaining any
  /// court data. Only fields that reached the explicit review picker count.
  Future<void> recordReview(UniversalAiTarget target, {required int reviewed,
      required int accepted}) async {
    if (reviewed < 0 || accepted < 0 || accepted > reviewed || reviewed > 10000) {
      throw ArgumentError('Invalid reviewed field counters');
    }
    if (reviewed == 0) return;
    final previous = _tail;
    final complete = Completer<void>();
    _tail = complete.future;
    if (previous != null) await previous;
    try {
      final entries = (await read().timeout(const Duration(seconds: 2))).toList();
      final index = entries.indexWhere((item) => item.key ==
        jsonEncode([target.providerId, target.modelId, target.credentialSlotId]));
      if (index < 0) return;
      final old = entries[index];
      final next = UniversalAiUsageEntry(providerId: old.providerId, modelId: old.modelId,
        credentialSlotId: old.credentialSlotId, requests: old.requests,
        successes: old.successes, failures: old.failures, totalLatencyMs: old.totalLatencyMs,
        inputTokens: old.inputTokens, outputTokens: old.outputTokens,
        tokenizedRequests: old.tokenizedRequests, requestLimit: old.requestLimit,
        requestsRemaining: old.requestsRemaining, tokenLimit: old.tokenLimit,
        tokensRemaining: old.tokensRemaining, quotaObservedAtUtc: old.quotaObservedAtUtc,
        reviewedFields: (old.reviewedFields + reviewed).clamp(0, 1000000000).toInt(),
        acceptedFields: (old.acceptedFields + accepted).clamp(0, 1000000000).toInt());
      entries[index] = next;
      final encoded = jsonEncode({'version': 1, 'stats': entries.map((item) => item.toJson()).toList()});
      if (utf8.encode(encoded).length <= _maxBytes) {
        await _write(encoded).timeout(const Duration(seconds: 2));
      }
    } finally {
      complete.complete();
      if (identical(_tail, complete.future)) _tail = null;
    }
  }
}
