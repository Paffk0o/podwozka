import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// One request seen by [FakeHttp].
class SeenRequest {
  SeenRequest(this.options, this.body);

  final RequestOptions options;
  final String body;

  Uri get uri => options.uri;
  Map<String, String> get form => Uri.splitQueryString(body);
}

/// Dio adapter that answers with a canned status/JSON, or throws a [DioException].
class FakeHttp implements HttpClientAdapter {
  FakeHttp({this.status = 200, this.json, this.failure});

  int status;
  Object? json;
  DioExceptionType? failure;
  final requests = <SeenRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = requestStream == null
        ? <int>[]
        : [for (final chunk in await requestStream.toList()) ...chunk];
    final data = options.data;
    requests.add(SeenRequest(options, bytes.isEmpty ? '${data ?? ''}' : utf8.decode(bytes)));
    final type = failure;
    if (type != null) throw DioException(requestOptions: options, type: type);
    return ResponseBody.fromString(
      jsonEncode(json ?? {}),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
