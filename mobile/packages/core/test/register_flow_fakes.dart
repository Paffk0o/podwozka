import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'fake_http.dart';

/// [FakeHttp] that can hold every response back until [gate] completes, so a test can look
/// at the screen while the request is in flight. [started] counts requests that reached the
/// transport (also those still waiting).
class GatedHttp extends FakeHttp {
  GatedHttp({super.status, super.json, super.failure});

  Completer<void>? gate;
  int started = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    started++;
    await gate?.future;
    return super.fetch(options, requestStream, cancelFuture);
  }
}
