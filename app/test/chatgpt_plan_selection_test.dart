import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:court_pairvi_register/services/chatgpt_plan_service.dart';
import 'package:court_pairvi_register/services/pairvi_ai.dart';
import 'package:flutter_test/flutter_test.dart';

const _profileKey = 'pairvi_chatgpt_profiles_v1';
const _id = 'oaiapp_synthetic';
const _old = ChatGptPlanSelection(_id, 'model-old');

String _selection(ChatGptPlanSelection value) =>
    jsonEncode({'id': value.id, 'model': value.model});
String _event(Map<String, dynamic> value) => 'data: ${jsonEncode(value)}\n\n';
String _completed([String answer = 'Token sharing works.']) =>
    _event({'type': 'response.output_text.delta', 'delta': answer}) +
    _event({'type': 'response.completed', 'response': {'status': 'completed'}});

class _Store implements PairviAiSettingsStore {
  final values = <String, String>{};
  int selectionWrites = 0;
  int failingSelectionReads = 0;
  bool failProfileReads = false;
  Future<void> Function(String value)? onSelectionWrite;

  _Store({bool previousSelection = true}) {
    values[_profileKey] = jsonEncode([{
      'client_id': _id,
      'subject': 'synthetic-subject',
      'id_token': 'synthetic-id-token',
      'access_token': 'synthetic-access-token',
      'scope': 'openid chatgpt.tokens.use.direct',
      'expires_at': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
    }]);
    if (previousSelection) values[ChatGptPlanSelection.storageKey] = _selection(_old);
  }

  @override
  Future<String?> read(String key) async {
    if (key == _profileKey && failProfileReads) throw StateError('synthetic storage read failure');
    if (key == ChatGptPlanSelection.storageKey && failingSelectionReads > 0) {
      failingSelectionReads--;
      throw StateError('synthetic storage read failure');
    }
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (key == ChatGptPlanSelection.storageKey) {
      selectionWrites++;
      final callback = onSelectionWrite;
      if (callback != null) return callback(value);
    }
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async { values.remove(key); }
}

class _Transport {
  final requests = <Map<String, dynamic>>[];
  List<Map<String, Object>> catalog = [
    {'visibility': 'list', 'slug': 'model-a', 'display_name': 'Synthetic A'},
    {'visibility': 'list', 'slug': 'model-b', 'display_name': 'Synthetic B'},
  ];
  Future<String> Function(Map<String, dynamic> payload)? onInference;

  Future<String> call(String method, Uri uri, {
    String? bearer,
    Map<String, String>? form,
    Map<String, dynamic>? payload,
    PairviAiCancellation? cancellation,
  }) async {
    requests.add({'method': method, 'path': uri.path, 'bearer': bearer,
      if (payload != null) 'payload': jsonDecode(jsonEncode(payload))});
    expect(uri.origin, 'https://api.openai.com');
    expect(bearer, 'synthetic-access-token');
    if (method == 'GET' && uri.path == '/v1/models') {
      return jsonEncode({'models': catalog});
    }
    if (method == 'POST' && uri.path == '/v1/responses') {
      final infer = onInference;
      return infer == null ? _completed() : await infer(payload!);
    }
    throw StateError('unexpected synthetic request');
  }
}

Matcher _storageError() => throwsA(isA<PairviAiException>()
    .having((error) => error.code, 'code', PairviAiErrorCode.storage));

void main() {
  test('atomic test saves only the catalogued account/model after full completion and readback', () async {
    final store = _Store();
    const policyKey = 'pairvi_ai_execution_policy_v1';
    store.values[policyKey] = 'existing-provider-policy';
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    final saved = await service.testAndSaveSelection(_id, 'model-a');
    expect(saved.sameAs(const ChatGptPlanSelection(_id, 'model-a')), isTrue);
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(saved), isTrue);
    expect(transport.requests.map((request) => request['path']), ['/v1/models', '/v1/responses']);
    final payload = transport.requests.last['payload'] as Map;
    expect(payload['model'], 'model-a');
    expect(payload['store'], false);
    expect(payload['stream'], true);
    expect(payload.keys.toSet(), {'model', 'input', 'store', 'stream'});
    expect(jsonEncode(payload), contains('Reply with exactly: Token sharing works.'));
    expect(store.selectionWrites, 1);
    expect(store.values[policyKey], 'existing-provider-policy');
  });

  test('in-flight test cannot interleave another save or logout or expose a pending choice', () async {
    final store = _Store();
    final transport = _Transport();
    final started = Completer<void>();
    final completion = Completer<String>();
    transport.onInference = (_) {
      started.complete();
      return completion.future;
    };
    final service = ChatGptPlanService(store: store, transport: transport.call);
    final saving = service.testAndSaveSelection(_id, 'model-a');
    await started.future;
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
    expect(store.selectionWrites, 0);
    await expectLater(service.testAndSaveSelection(_id, 'model-b'), throwsA(isA<ChatGptPlanException>()));
    await expectLater(service.signOut(_id), throwsA(isA<ChatGptPlanException>()));
    completion.complete(_completed());
    expect((await saving).model, 'model-a');
    expect(transport.requests.length, 2);
  });

  test('partial, failed and wrong-answer inference never overwrites the previous choice', () async {
    for (final response in [
      _event({'type': 'response.output_text.delta', 'delta': 'Token sharing works.'}),
      _event({'type': 'response.failed'}),
      _completed('Something else'),
    ]) {
      final store = _Store();
      final transport = _Transport()..onInference = (_) async => response;
      final service = ChatGptPlanService(store: store, transport: transport.call);
      await expectLater(service.testAndSaveSelection(_id, 'model-a'), throwsA(isA<ChatGptPlanException>()));
      expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
      expect(store.selectionWrites, 0);
      transport.onInference = (_) async => _completed();
      expect((await service.testAndSaveSelection(_id, 'model-a')).model, 'model-a');
    }
  });

  test('a hidden or removed model is rejected before inference or quota reservation', () async {
    final store = _Store();
    final transport = _Transport()..catalog = [
      {'visibility': 'hidden', 'slug': 'model-a', 'display_name': 'Unavailable'},
    ];
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'),
      throwsA(isA<ChatGptPlanException>().having((error) => error.code, 'code', PairviAiErrorCode.modelUnavailable)));
    expect(transport.requests.length, 1);
    expect(store.values.containsKey('pairvi_ai_daily_count_v1'), isFalse);
    expect(store.selectionWrites, 0);
  });

  test('profile replacement after inference cannot inherit the previous identity test', () async {
    final store = _Store();
    final transport = _Transport()..onInference = (_) async {
      final entries = jsonDecode(store.values[_profileKey]!) as List;
      entries.single['subject'] = 'different-synthetic-subject';
      store.values[_profileKey] = jsonEncode(entries);
      return _completed();
    };
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'),
      throwsA(isA<ChatGptPlanException>().having((error) => error.code, 'code', PairviAiErrorCode.settingsChanged)));
    expect(store.selectionWrites, 0);
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
  });

  test('silent dropped writes report storage failure and retain the previous verified choice', () async {
    final store = _Store()..onSelectionWrite = (_) async {};
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'), _storageError());
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
  });

  test('a write that changes storage then throws restores the previous choice', () async {
    final store = _Store();
    var firstWrite = true;
    store.onSelectionWrite = (value) async {
      store.values[ChatGptPlanSelection.storageKey] = value;
      if (firstWrite) {
        firstWrite = false;
        throw StateError('synthetic partial-write failure');
      }
    };
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'), _storageError());
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
  });

  test('readback failure is a storage failure and does not report a successful save', () async {
    final store = _Store();
    store.onSelectionWrite = (value) async {
      store.values[ChatGptPlanSelection.storageKey] = value;
      if ((jsonDecode(value) as Map)['model'] == 'model-a') store.failingSelectionReads = 1;
    };
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'), _storageError());
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
  });

  test('wrong model readback and failed rollback clear the uncertain choice', () async {
    final store = _Store();
    store.onSelectionWrite = (_) async {
      store.values[ChatGptPlanSelection.storageKey] = _selection(
        const ChatGptPlanSelection(_id, 'untested-model'));
    };
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'), _storageError());
    expect(await ChatGptPlanSelection.read(store: store), isNull);
    await expectLater(service.chat(const ChatGptPlanSelection(_id, 'untested-model'),
      [{'role': 'user', 'content': 'synthetic prompt'}]),
      throwsA(isA<PairviAiException>().having((error) => error.code, 'code', PairviAiErrorCode.settingsChanged)));
    expect(transport.requests.length, 2);
  });

  test('profile storage failure is not mislabeled as a network failure', () async {
    final store = _Store()..failProfileReads = true;
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await expectLater(service.testAndSaveSelection(_id, 'model-a'), _storageError());
    expect(transport.requests, isEmpty);
  });

  test('test-only keeps selection unchanged; legacy save still performs a complete test', () async {
    final store = _Store();
    final transport = _Transport();
    final service = ChatGptPlanService(store: store, transport: transport.call);
    await service.testConnection(_id, 'model-a');
    expect((await ChatGptPlanSelection.read(store: store))!.sameAs(_old), isTrue);
    expect(store.selectionWrites, 0);
    transport.requests.clear();
    await service.saveSelection(_id, 'model-b');
    expect(transport.requests.map((request) => request['path']), ['/v1/models', '/v1/responses']);
    expect((await ChatGptPlanSelection.read(store: store))!.model, 'model-b');
  });

  test('actual ChatGPT proposal path retains DAK schema, evidence and selected-page metadata', () async {
    final store = _Store()..values[ChatGptPlanSelection.storageKey] = _selection(
      const ChatGptPlanSelection(_id, 'model-a'));
    final transport = _Transport()..onInference = (_) async => _completed(jsonEncode({
      'action': 'caseDraft', 'query': '', 'cases': [{
        'fields': [
          {'key': 'dak_category', 'value': 'surrenderNotice', 'evidence': 'आत्मसमर्पण सूचना', 'page': 1},
          {'key': 'applicant_name', 'value': 'परीक्षण व्यक्ति', 'evidence': 'आवेदक का नाम: परीक्षण व्यक्ति', 'page': 1},
        ], 'people': [],
      }],
    }));
    final attachment = PairviAiAttachment(name: 'synthetic-page.jpg',
      bytes: Uint8List.fromList([255, 216, 255, 217]), mimeType: 'image/jpeg',
      pages: 1, sourcePages: [21]);
    final service = ChatGptPlanService(store: store, transport: transport.call);
    final plan = await service.propose(selection: const ChatGptPlanSelection(_id, 'model-a'),
      instruction: 'डाक पढ़ें', caseOnly: true, form: PairviAiForm.dak, attachments: [attachment]);
    expect(plan.action, PairviAiAction.caseDraft);
    expect(plan.cases.single.fields.map((field) => field.key), containsAll(['dak_category', 'applicant_name']));
    expect(plan.cases.single.fields.every((field) => field.page == 1), isTrue);
    expect(attachment.originalPage(1), 21);
    final payload = transport.requests.single['payload'] as Map;
    expect(payload['instructions'], contains('Receiving form: dak'));
    expect(payload['instructions'], contains('Keep each letter separate'));
    expect(payload['instructions'], contains('Do not apply FIR/charge-sheet precedence'));
    expect(payload['store'], false);
    expect(payload.containsKey('tools'), isFalse);
    expect(jsonEncode(payload), contains('data:image/jpeg;base64,'));
  });
}
