part of 'pairvi_ai.dart';

/// A fake can exercise key lifecycle and local limits without platform storage.
abstract interface class PairviAiSettingsStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _PairviAiSecureStore implements PairviAiSettingsStore {
  const _PairviAiSecureStore();

  @override
  Future<String?> read(String key) => SecureSettings.read(key);
  @override
  Future<void> write(String key, String value) =>
      SecureSettings.write(key, value);
  @override
  Future<void> delete(String key) => SecureSettings.delete(key);
}

/// Keep a request's credential and chosen model from the same saved snapshot.
/// Default object formatting deliberately does not expose the credential.
class PairviAiSavedSelection {
  const PairviAiSavedSelection({required this.apiKey, required this.model});
  final String apiKey;
  final String model;
}

class PairviAiSettings {
  // Keep the original secure-store name so existing legacy keys survive.
  static const _key = 'pairvi_gemini_personal_key_v1';
  static const _modelKey = 'pairvi_gemini_selected_model_v1';
  static const preferredModelId = 'gemini-3.8-flash';
  static const maxKeyLength = GoogleApiKey.maxLength;

  /// Default device-wide budget. Users can select a larger or smaller budget
  /// without resetting usage or changing any provider's own quota/billing.
  static const maxRequestsPerDay = 100;
  static const dailyLimitOptions = <int>[10, 25, 50, 100, 200, 500];
  static const _limitKey = 'pairvi_ai_daily_limit_v1';
  static const _usageKey = 'pairvi_ai_daily_count_v1';
  static const _defaultStore = _PairviAiSecureStore();
  static Future<void>? _configurationTail;
  static const _storageError = PairviAiException(
    'सुरक्षित स्टोरेज उपलब्ध नहीं है। Key और मॉडल की सेटिंग दोबारा जाँचें।',
    code: PairviAiErrorCode.storage,
  );
  static const _changedError = PairviAiException(
    'API Key बदल चुकी है। उपलब्ध मॉडल की सूची दोबारा लाएँ और फिर जाँचें।',
    code: PairviAiErrorCode.settingsChanged,
  );

  // Serialize only local configuration operations, never provider requests.
  // Queue completion stays successful even when an operation fails, so later
  // reads and changes are not poisoned by an earlier storage error.
  static Future<T> _configuration<T>(Future<T> Function() operation) async {
    final previous = _configurationTail;
    final complete = Completer<void>();
    final pending = complete.future;
    _configurationTail = pending;
    if (previous != null) await previous;
    try {
      return await operation();
    } on PairviAiException {
      rethrow;
    } catch (_) {
      throw _storageError;
    } finally {
      // Do not retain a completed future from a disposed async context. A
      // queued operation owns the tail already, so only clear our own tail.
      if (identical(_configurationTail, pending)) _configurationTail = null;
      complete.complete();
    }
  }

  // These helpers are called only while the configuration lock is held.
  static Future<String?> _readKey(PairviAiSettingsStore target) async {
    final key = await target.read(_key);
    return key != null && validKey(key) ? normalizeKey(key) : null;
  }

  static Future<String?> _readModel(PairviAiSettingsStore target) async {
    final model = await target.read(_modelKey);
    return model != null && PairviAiModel.validId(model) ? model : null;
  }

  static Future<int> _readDailyLimit(PairviAiSettingsStore target) async {
    final raw = await target.read(_limitKey);
    if (raw == null) return maxRequestsPerDay;
    final limit = int.tryParse(raw);
    if (limit == null || !dailyLimitOptions.contains(limit)) {
      throw _storageError;
    }
    return limit;
  }

  static Future<int> readDailyLimit({PairviAiSettingsStore? store}) =>
      _configuration(() => _readDailyLimit(store ?? _defaultStore));

  static Future<void> saveDailyLimit(
    int limit, {
    PairviAiSettingsStore? store,
  }) => _configuration(() async {
    if (!dailyLimitOptions.contains(limit)) {
      throw const PairviAiException(
        'सूची से दैनिक AI सीमा चुनें।',
        code: PairviAiErrorCode.localLimit,
      );
    }
    await (store ?? _defaultStore).write(_limitKey, '$limit');
  });

  // A local safety limit, not a provider-side billing guarantee.
  static Future<void> reserveRequest({
    PairviAiSettingsStore? store,
    DateTime? now,
  }) async {
    // The existing configuration queue serializes quota reservations,
    // while independent provider HTTP requests may run concurrently.
    try {
      await _configuration(() async {
        final target = store ?? _defaultStore;
        final limit = await _readDailyLimit(target);
        final day = (now ?? DateTime.now()).toUtc().toIso8601String().substring(
          0,
          10,
        );
        final savedUsage = await target.read(_usageKey);
        var count = 0;
        if (savedUsage != null) {
          final previous = savedUsage.split(':');
          final savedDay = previous.length == 2 ? previous.first : '';
          final savedCount = previous.length == 2 ? int.tryParse(previous.last) : null;
          final parsedDay = DateTime.tryParse(savedDay);
          if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(savedDay) ||
              parsedDay == null || parsedDay.toIso8601String().substring(0, 10) != savedDay ||
              savedCount == null || savedCount < 0 || savedDay.compareTo(day) > 0) {
            throw _storageError;
          }
          if (savedDay == day) count = savedCount;
        }
        if (count < 0 || count >= limit) {
          throw PairviAiException(
            'फोन की दैनिक AI सीमा ($limit) पूरी हुई। AI सेटिंग्स में सीमा जाँचें या स्थानीय निर्देश प्रयोग करें।',
            code: PairviAiErrorCode.localLimit,
          );
        }
        await target.write(_usageKey, '$day:${count + 1}');
      });
    } on PairviAiException {
      rethrow;
    } catch (_) {
      throw _storageError;
    }
  }

  static String normalizeKey(String key) => GoogleApiKey.normalize(key);
  static bool validKey(String key) => GoogleApiKey.valid(key);

  static Future<String?> readKey({PairviAiSettingsStore? store}) =>
      _configuration(() => _readKey(store ?? _defaultStore));

  /// Saving is offline. A list or generation request never gates persistence.
  static Future<void> saveKey(
    String key, {
    PairviAiSettingsStore? store,
  }) async {
    final normalized = normalizeKey(key);
    if (!validKey(normalized)) {
      throw const PairviAiException(
        'API Key खाली है, बहुत लंबी है या उसके बीच खाली जगह / अदृश्य अक्षर हैं। Key फिर से कॉपी करें।',
        code: PairviAiErrorCode.invalidKeyFormat,
      );
    }
    await _configuration(() async {
      final target = store ?? _defaultStore;
      final previous = await target.read(_key);
      if (previous == null || normalizeKey(previous) != normalized) {
        // A model selected using a different key is not an access guarantee.
        await target.delete(_modelKey);
      }
      await target.write(_key, normalized);
    });
  }

  static Future<String?> readModel({PairviAiSettingsStore? store}) =>
      _configuration(() => _readModel(store ?? _defaultStore));

  static Future<void> saveModel(
    String id, {
    required String expectedKey,
    required List<PairviAiModel> availableModels,
    PairviAiSettingsStore? store,
  }) async {
    if (!PairviAiModel.validId(id) ||
        !availableModels.any((model) => model.id == id)) {
      throw const PairviAiException(
        'उपलब्ध मॉडल की सूची से मॉडल चुनें।',
        code: PairviAiErrorCode.modelNotSelected,
      );
    }
    await _configuration(() async {
      final target = store ?? _defaultStore;
      await _requireMatchingKey(target, expectedKey);
      await target.write(_modelKey, id);
    });
  }

  static Future<String> _requireMatchingKey(
    PairviAiSettingsStore target,
    String expectedKey,
  ) async {
    final key = await _readKey(target);
    if (key == null) {
      throw const PairviAiException(
        'पहले API Key सुरक्षित करें।',
        code: PairviAiErrorCode.missingKey,
      );
    }
    if (!validKey(expectedKey) || key != normalizeKey(expectedKey)) {
      throw _changedError;
    }
    return key;
  }

  static Future<PairviAiSavedSelection> readSelection({
    required String expectedKey,
    PairviAiSettingsStore? store,
  }) => _configuration(() async {
    final target = store ?? _defaultStore;
    final key = await _requireMatchingKey(target, expectedKey);
    final model = await _readModel(target);
    if (model == null) {
      throw const PairviAiException(
        'AI सेटिंग्स में उपलब्ध मॉडल की सूची लाकर मॉडल चुनें और सुरक्षित करें।',
        code: PairviAiErrorCode.modelNotSelected,
      );
    }
    return PairviAiSavedSelection(apiKey: key, model: model);
  });

  static Future<void> removeKey({PairviAiSettingsStore? store}) =>
      _configuration(() async {
        final target = store ?? _defaultStore;
        await target.delete(_key);
        await target.delete(_modelKey);
      });
}
