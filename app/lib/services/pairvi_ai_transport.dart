part of 'pairvi_ai.dart';

class PairviAiModel {
  const PairviAiModel({required this.id, required this.displayName});
  final String id;
  final String displayName;

  /// Only a resource ID is stored. Server-provided URLs are never followed.
  static bool validId(String id) =>
      id.length <= 160 &&
      RegExp(r'^gemini-[a-z0-9][a-z0-9._-]*$').hasMatch(id) &&
      !RegExp(
        r'(?:^|-)(?:embedding|tts|image|imagen|audio|live|robotics|computer-use|decision)(?:-|$)',
      ).hasMatch(id);
}

class PairviAiHttpResponse {
  const PairviAiHttpResponse(this.statusCode, this.bytes);
  final int statusCode;
  final List<int> bytes;
}

/// Transport injection prevents unit tests from needing live credentials.
abstract interface class PairviAiTransport {
  Future<PairviAiHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
    required int maxResponseBytes,
  });
}

class _PairviAiHttpTransport implements PairviAiTransport {
  const _PairviAiHttpTransport({this.cancellation});
  final PairviAiCancellation? cancellation;

  @override
  Future<PairviAiHttpResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
    required int maxResponseBytes,
  }) async {
    cancellation?.throwIfCancelled();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    final removeListener = cancellation?._listen(
      () => client.close(force: true),
    );
    try {
      return await (() async {
        final request = await client.openUrl(method, uri);
        cancellation?.throwIfCancelled();
        request.followRedirects = false;
        headers.forEach(request.headers.set);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await request.close();
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response) {
          cancellation?.throwIfCancelled();
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw const PairviAiException('Gemini उत्तर बहुत बड़ा है।');
          }
          bytes.add(chunk);
        }
        return PairviAiHttpResponse(response.statusCode, bytes.takeBytes());
      })().timeout(timeout);
    } finally {
      removeListener?.call();
      client.close(force: true);
    }
  }
}
