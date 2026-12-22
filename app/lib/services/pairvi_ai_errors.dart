part of 'pairvi_ai.dart';

enum PairviAiErrorCode {
  cancelled,
  invalidKeyFormat,
  missingKey,
  invalidKey,
  keyRestricted,
  quotaExceeded,
  modelUnavailable,
  modelNotSelected,
  settingsChanged,
  projectPrerequisite,
  requestRejected,
  network,
  timeout,
  serviceUnavailable,
  invalidResponse,
  localLimit,
  storage,
}

class PairviAiException implements Exception {
  const PairviAiException(
    this.message, {
    this.code = PairviAiErrorCode.invalidResponse,
  });
  final String message;
  final PairviAiErrorCode code;

  @override
  String toString() => 'PairviAiException(${code.name}): $message';
}
