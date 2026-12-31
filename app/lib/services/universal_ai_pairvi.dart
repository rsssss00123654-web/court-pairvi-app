import 'dart:convert';

import 'pairvi_ai.dart';
import 'universal_ai_gateway.dart';

/// Text-only court extraction bridge. The caller must obtain destination and
/// cost consent before calling this service. It does not send attachments or
/// database values and never treats provider text as a verified court record.
class UniversalAiPairviBridge {
  const UniversalAiPairviBridge({this.gateway = const UniversalAiGateway()});
  final UniversalAiGateway gateway;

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
    // Reuse the app's bounded request builder and exact form-specific schema.
    final body = PairviAiClient.requestBody(instruction, caseOnly: caseOnly,
      form: form, eventKind: eventKind);
    final system = body['systemInstruction'] as Map;
    final parts = system['parts'] as List;
    final prompt = parts.map((part) => (part as Map)['text'] as String).join('\n');
    final schema = PairviAiClient.responseSchemaFor(
      draftOnly: caseOnly || form != PairviAiForm.caseDraft);
    final request = UniversalAiRequest(model: model,
      instruction: '$prompt\nJSON schema: ${jsonEncode(schema)}',
      prompt: instruction);
    await PairviAiSettings.reserveRequest(store: store);
    cancellation?.throwIfCancelled();
    final pending = gateway.execute(provider: provider, apiKey: apiKey,
      request: request, transport: transport, accountId: accountId);
    final text = await (cancellation?.waitFor(pending) ?? pending);
    cancellation?.throwIfCancelled();
    return PairviAiDecoder.decode(text, instruction: instruction,
      hasDocument: false, caseOnly: caseOnly, documentPages: 0,
      form: form, eventKind: eventKind);
  }
}
