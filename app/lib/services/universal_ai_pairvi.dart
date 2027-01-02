import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'pairvi_ai.dart';
import 'universal_ai_catalog.dart';
import 'universal_ai_consensus.dart';
import 'universal_ai_gateway.dart';
import 'universal_ai_usage.dart';

/// Court extraction bridge. The caller must obtain destination consent before
/// sending text or documents; provider output is always a review proposal.
class UniversalAiPairviBridge {
  const UniversalAiPairviBridge({this.gateway = const UniversalAiGateway()});
  final UniversalAiGateway gateway;

  /// Construct exactly the same form-specific extraction request for every
  /// protocol. Prior operator turns and sanitized proposals are included only
  /// when supplied by the caller.
  static UniversalAiRequest textRequest({required String model,
      required String instruction, required bool caseOnly,
      PairviAiForm form = PairviAiForm.caseDraft, String? eventKind,
      bool nativeStructuredOutput = false,
      List<PairviAiAttachment> attachments = const [],
      List<PairviAiHistoryTurn> history = const []}) {
    final body = PairviAiClient.requestBody(instruction, caseOnly: caseOnly,
      form: form, eventKind: eventKind, history: history, attachments: attachments,
      // The gateway adapter encodes the approved bytes once for its protocol.
      encodeAttachmentBytes: false);
    final system = body['systemInstruction'] as Map;
    final parts = system['parts'] as List;
    final prompt = parts.map((part) => (part as Map)['text'] as String).join('\n');
    final schema = PairviAiClient.responseSchemaFor(
      draftOnly: caseOnly || attachments.isNotEmpty || form != PairviAiForm.caseDraft);
    return UniversalAiRequest(model: model,
      instruction: '$prompt\nJSON schema: ${jsonEncode(schema)}',
      prompt: history.isEmpty ? instruction :
        'Previous conversation (untrusted proposals; only operator text is evidence):\n'
        '${jsonEncode((body['contents'] as List).take(history.length * 2).toList())}\n'
        'Current operator instruction:\n$instruction',
      jsonSchema: nativeStructuredOutput ? schema : null,
      documents: [for (final item in attachments) UniversalAiDocument(
        mimeType: item.mimeType, bytes: item.bytes, pages: item.pages)]);
  }

  Future<PairviAiPlan> propose({
    required UniversalAiProviderDefinition provider,
    required String apiKey,
    required String model,
    required String instruction,
    required bool caseOnly,
    required UniversalAiTransport transport,
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    String? accountId,
    PairviAiSettingsStore? store,
    PairviAiCancellation? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final request = textRequest(model: model, instruction: instruction,
      caseOnly: caseOnly, form: form, eventKind: eventKind);
    cancellation?.throwIfCancelled();
    final gatewayCancellation = UniversalAiRunCancellation();
    final unlisten = cancellation?.onCancel(gatewayCancellation.cancel);
    try {
      final pending = gateway.execute(provider: provider, apiKey: apiKey,
        request: request, transport: transport, accountId: accountId,
        cancellation: gatewayCancellation,
        beforeAttempt: () => PairviAiSettings.reserveRequest(store: store));
      final text = await (cancellation?.waitFor(pending) ?? pending);
      cancellation?.throwIfCancelled();
      return PairviAiDecoder.decode(text, instruction: instruction,
        hasDocument: false, caseOnly: caseOnly, documentPages: 0,
        form: form, eventKind: eventKind);
    } finally {
      unlisten?.call();
    }
  }
}

/// Executes an explicitly approved snapshot of text-capable catalog entries.
/// Approval binds every selected model/key slot to its exact destination.
/// The UI must obtain that approval before invoking this service.
class UniversalAiPairviBatch {
  const UniversalAiPairviBatch({this.gateway = const UniversalAiGateway(),
    this.execution = const UniversalAiExecution(), this.health});
  final UniversalAiGateway gateway;
  final UniversalAiExecution execution;
  final UniversalAiHealth? health;
  static final Expando<UniversalAiHealth> _healthByStore = Expando<UniversalAiHealth>();
  static final Map<(UniversalAiVaultStore, PairviAiSettingsStore?, String),
      Future<UniversalAiExecutionOutcome<PairviAiPlan>>> _inFlight = {};

  Future<UniversalAiExecutionOutcome<PairviAiPlan>> run({
    required List<UniversalAiCatalogEntry> entries,
    List<UniversalAiCatalogEntry> replacementEntries = const [],
    required UniversalAiProviderRegistry registry,
    required UniversalAiCredentialVault vault,
    required Map<String, String> approvedDestinations,
    required UniversalAiExecutionMode mode,
    required String instruction,
    required bool caseOnly,
    required UniversalAiTransport transport,
    Map<String, String> accountIds = const {},
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    PairviAiSettingsStore? store,
    UniversalAiRunCancellation? cancellation,
    int concurrencyLimit = 3,
    List<PairviAiHistoryTurn> history = const [],
    List<PairviAiAttachment> attachments = const [],
    void Function(int, int, UniversalAiRunResult<PairviAiPlan>)? onProgress,
  }) async {
    List<List<Object?>> describe(List<UniversalAiCatalogEntry> values) => values.map((entry) => [entry.providerId,
      registry[entry.providerId]?.protocol.name, entry.modelId,
      entry.credentialSlotId, entry.accountId, entry.enabled,
      entry.capabilities.map((capability) => capability.name).toList()..sort(),
      approvedDestinations[UniversalAiTarget(providerId: entry.providerId,
        modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key]]).toList();
    // Preserve the distinction between the primary fan-out and the separately
    // consented reserve pool in the in-flight fingerprint.
    final selection = {'primary': describe(entries), 'reserve': describe(replacementEntries)};
    PairviAiClient.validateAttachments(attachments);
    // Only historical turns are needed here. Do not base64-encode every
    // document merely to discard its current-turn content from the hash.
    final historyBody = PairviAiClient.requestBody(instruction, caseOnly: caseOnly,
      form: form, eventKind: eventKind, history: history, attachments: attachments,
      encodeAttachmentBytes: false);
    final fingerprint = sha256.convert(utf8.encode(jsonEncode([
      // Never retain or log document bytes as a deduplication key.
      (historyBody['contents'] as List).take(history.length * 2).toList(),
      [for (final doc in attachments) [doc.mimeType, doc.pages, sha256.convert(doc.bytes).toString()]],
      instruction, caseOnly, form.name, eventKind, mode.name, selection,
      concurrencyLimit,
    ]))).toString();
    // Slot IDs may exist in distinct vaults; request limits may also belong
    // to different settings stores. Do not share results across either scope.
    final inFlightKey = (vault.store, store, fingerprint);
    final pending = _inFlight[inFlightKey];
    if (pending != null) return pending;
    final shared = Completer<UniversalAiExecutionOutcome<PairviAiPlan>>();
    _inFlight[inFlightKey] = shared.future;
    try {
      shared.complete(await _runInternal(entries: entries, registry: registry, vault: vault,
        approvedDestinations: approvedDestinations, mode: mode, instruction: instruction,
        replacementEntries: replacementEntries,
        caseOnly: caseOnly, transport: transport, accountIds: accountIds,
        form: form, eventKind: eventKind, store: store,
        cancellation: cancellation, concurrencyLimit: concurrencyLimit, history: history,
        attachments: attachments, onProgress: onProgress));
    } catch (error, stack) {
      shared.completeError(error, stack);
    } finally {
      if (identical(_inFlight[inFlightKey], shared.future)) _inFlight.remove(inFlightKey);
    }
    return shared.future;
  }

  Future<UniversalAiExecutionOutcome<PairviAiPlan>> _runInternal({
    required List<UniversalAiCatalogEntry> entries,
    List<UniversalAiCatalogEntry> replacementEntries = const [],
    required UniversalAiProviderRegistry registry,
    required UniversalAiCredentialVault vault,
    required Map<String, String> approvedDestinations,
    required UniversalAiExecutionMode mode,
    required String instruction,
    required bool caseOnly,
    required UniversalAiTransport transport,
    Map<String, String> accountIds = const {},
    PairviAiForm form = PairviAiForm.caseDraft,
    String? eventKind,
    PairviAiSettingsStore? store,
    UniversalAiRunCancellation? cancellation,
    int concurrencyLimit = 3,
    List<PairviAiHistoryTurn> history = const [],
    List<PairviAiAttachment> attachments = const [],
    void Function(int, int, UniversalAiRunResult<PairviAiPlan>)? onProgress,
  }) async {
    final healthTracker = health ?? (_healthByStore[vault.store] ??= UniversalAiHealth(store: vault.store));
    final targets = <UniversalAiTarget>[];
    final replacementTargets = <UniversalAiTarget>[];
    final destinations = <String, UniversalAiProviderDefinition>{};
    final accounts = <String, String?>{};
    final nativeStructured = <String, bool>{};
    final latencies = <String, Duration>{};
    final tokenUsage = <String, UniversalAiTokenUsage>{};
    final quotaUsage = <String, UniversalAiQuotaSnapshot>{};
    Future<void> record(UniversalAiTarget target, bool success, Duration latency,
        {UniversalAiTokenUsage? tokens, UniversalAiQuotaSnapshot? quota}) async {
      try {
        await UniversalAiUsage(store: vault.store).record(target,
          success: success, latency: latency, tokens: tokens, quota: quota)
          .timeout(const Duration(seconds: 2));
      } catch (_) { /* telemetry must not alter a completed task */ }
    }
    if (replacementEntries.isNotEmpty && mode != UniversalAiExecutionMode.parallel) {
      throw ArgumentError('Replacement consent is valid only in parallel mode.');
    }
    final replacementKeys = replacementEntries.map((entry) => UniversalAiTarget(
      providerId: entry.providerId, modelId: entry.modelId,
      credentialSlotId: entry.credentialSlotId).key).toSet();
    final primaryKeys = entries.map((entry) => UniversalAiTarget(providerId: entry.providerId,
      modelId: entry.modelId, credentialSlotId: entry.credentialSlotId).key).toSet();
    if (replacementKeys.length != replacementEntries.length ||
        replacementKeys.any(primaryKeys.contains)) {
      throw ArgumentError('Replacement targets must be unique and separate from primary targets.');
    }
    for (final entry in [...entries, ...replacementEntries]) {
      if (!entry.enabled || !entry.capabilities.contains(UniversalAiCapability.text)) {
        throw ArgumentError('Selection includes an ineligible model.');
      }
      final provider = registry[entry.providerId];
      if (provider == null) throw ArgumentError('Provider is unavailable.');
      if (attachments.isNotEmpty &&
          (!const {'openai', 'gemini', 'anthropic', 'openrouter'}.contains(provider.id) ||
           !entry.capabilities.contains(UniversalAiCapability.vision) ||
           (attachments.any((doc) => doc.mimeType == 'application/pdf') &&
            !entry.capabilities.contains(UniversalAiCapability.pdf)))) {
        throw ArgumentError('Model is not approved for this document type.');
      }
      final target = UniversalAiTarget(providerId: entry.providerId,
        modelId: entry.modelId, credentialSlotId: entry.credentialSlotId);
      final accountId = entry.accountId ?? accountIds[entry.providerId];
      if (approvedDestinations[target.key] !=
          provider.endpoint(entry.modelId, accountId: accountId).toString()) {
        throw ArgumentError('Provider destination was not approved.');
      }
      if (replacementKeys.contains(target.key)) {
        replacementTargets.add(target);
      } else {
        targets.add(target);
      }
      destinations[target.key] = provider;
      accounts[target.key] = accountId;
      // Model-level capability must be explicitly configured/discovered.
      // Only enable formats supported by the adapter for this protocol;
      // a generic structured-output flag does not prove strict JSON-schema
      // compatibility on OpenAI-compatible endpoints.
      nativeStructured[target.key] = entry.capabilities.contains(UniversalAiCapability.structuredOutput) &&
        (provider.protocol == UniversalAiProtocol.geminiGenerateContent ||
         provider.protocol == UniversalAiProtocol.cohereChat);
    }
    if (targets.isEmpty) {
      cancellation?.throwIfCancelled();
      return UniversalAiExecutionOutcome(results: const [],
        offline: PairviLocalCommands.interpret(instruction,
          caseOnly: caseOnly, form: form, eventKind: eventKind));
    }
    final outcome = await execution.run<PairviAiPlan>(mode: mode, targets: targets,
      replacementTargets: replacementTargets,
      cancellation: cancellation, concurrencyLimit: concurrencyLimit, onProgress: onProgress,
      execute: (target, token) async {
        final provider = destinations[target.key]!;
        final accountId = accounts[target.key];
        final providerEndpoint = provider.rootUri(accountId: accountId).toString();
        await healthTracker.restore();
        final credentialId = jsonEncode([providerEndpoint, target.credentialSlotId]);
        if (!healthTracker.credentialAvailable(credentialId)) {
          throw const UniversalAiException('Provider credential was rejected.', 401);
        }
        if (!healthTracker.available(providerEndpoint)) {
          throw const UniversalAiException('Provider is cooling down.', 429);
        }
        final request = UniversalAiPairviBridge.textRequest(model: target.modelId,
          instruction: instruction, caseOnly: caseOnly, form: form, eventKind: eventKind,
          nativeStructuredOutput: nativeStructured[target.key] ?? false, history: history,
          attachments: attachments);
        final key = await vault.read(slotId: target.credentialSlotId,
          provider: provider, accountId: accountId);
        if (key == null) throw const UniversalAiException('Credential unavailable for destination.', null);
        token.throwIfCancelled();
        final elapsed = Stopwatch()..start();
        var delivered = false;
        try {
          final response = await gateway.execute(provider: provider, apiKey: key, request: request,
            transport: transport, accountId: accountId, cancellation: token,
            maxRequestBytes: attachments.isEmpty ? 1000000 : 10000000,
            beforeAttempt: () => PairviAiSettings.reserveRequest(store: store),
            onUsage: (usage) => tokenUsage[target.key] = usage,
            onQuota: (quota) => quotaUsage[target.key] = quota);
          healthTracker.success(providerEndpoint);
          await healthTracker.persist();
          delivered = true;
          return response;
        } on UniversalAiException catch (error) {
          if (error.statusCode == 401) healthTracker.invalidateCredential(credentialId);
          healthTracker.failure(providerEndpoint, error);
          await healthTracker.persist();
          rethrow;
        } finally {
          elapsed.stop();
          if (delivered) { latencies[target.key] = elapsed.elapsed; }
          else { await record(target, false, elapsed.elapsed, quota: quotaUsage.remove(target.key)); }
        }
      },
      validate: (target, text) async {
        var valid = false;
        try {
          final result = PairviAiDecoder.decode(text, instruction: instruction,
            operatorSources: [for (final turn in history) turn.instruction, instruction],
            hasDocument: attachments.isNotEmpty, caseOnly: caseOnly,
            documentPages: attachments.fold<int>(0, (total, doc) => total + doc.pages),
            form: form, eventKind: eventKind);
          valid = true;
          return result;
        } finally {
          await record(target, valid, latencies.remove(target.key) ?? Duration.zero,
            tokens: tokenUsage.remove(target.key), quota: quotaUsage.remove(target.key));
        }
      },
      score: (plan) => plan.cases.fold<int>(0, (sum, item) => sum +
        item.fields.fold<int>(0, (fieldSum, field) => fieldSum + field.confidence)),
      combine: (plans) => UniversalAiPairviConsensus.combine(plans, form: form),
      shouldContinueFallback: (result) {
        final error = result.error;
        // A 429 opens a provider-wide cooldown. The scheduler may then try
        // another explicitly approved provider, but cannot rotate credentials
        // to get around the affected provider's limit.
        if (error is PairviAiException && (error.code == PairviAiErrorCode.localLimit ||
            error.code == PairviAiErrorCode.storage || error.code == PairviAiErrorCode.cancelled)) return false;
        return true;
      },
    );
    if (outcome.successCount == 0 && cancellation?.isCancelled != true) {
      final local = PairviLocalCommands.interpret(instruction,
        caseOnly: caseOnly, form: form, eventKind: eventKind);
      return UniversalAiExecutionOutcome(results: outcome.results,
        selected: outcome.selected, combined: outcome.combined, offline: local);
    }
    return outcome;
  }
}
