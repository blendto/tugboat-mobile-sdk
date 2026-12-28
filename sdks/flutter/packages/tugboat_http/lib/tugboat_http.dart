import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:tugboat/tugboat.dart';

/// Records network evidence for requests sent through [inner].
///
/// [routeResolver] maps the original URL to a bounded absolute route such as
/// `/orders/:id`. Return null to skip a request. It runs only while Tugboat
/// accepts evidence. The adapter never subscribes to request or response bodies.
///
/// Wrap a retrying client on the outside to observe one logical call.
/// Closing this client closes [inner].
///
/// If [inner] (or a client below it) is another [TugboatHttpClient], the
/// outermost one records the call and the inner one skips it, so each call is
/// recorded once. The mark is a [Zone] value on the inner send for the same
/// method and URL; it is never a header and never leaves the process. A
/// different request made while that send runs (a token fetch, say) is its own
/// call. Install one adapter per client stack all the same.
class TugboatHttpClient extends http.BaseClient {
  TugboatHttpClient(http.Client inner, {required this.routeResolver})
    : _inner = inner;

  static final Object _markKey = Object();

  final http.Client _inner;

  /// Maps a URL to the route to include in evidence.
  final String? Function(Uri url) routeResolver;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_isMarkedByOuterClient(request)) return _inner.send(request);
    final call = _begin(request);
    final http.StreamedResponse response;
    try {
      // The mark exists only while this client records the call.
      response = call == null
          ? await _inner.send(request)
          : await runZoned(
              () => _inner.send(request),
              zoneValues: {_markKey: (request.method, request.url)},
            );
    } catch (error) {
      try {
        call?.fail(
          failure: error is http.RequestAbortedException
              ? TugboatNetworkFailure.cancelled
              : TugboatNetworkFailure.networkError,
          requestSize: _requestSize(request),
        );
      } catch (_) {
        // Preserve the transport's original failure.
      }
      rethrow;
    }
    try {
      call?.complete(
        statusCode: response.statusCode,
        requestSize: _requestSize(request),
        responseSize: _responseSize(request, response),
      );
    } catch (_) {
      // Evidence failures must never prevent delivery of a response.
    }
    return response;
  }

  TugboatNetworkBodySize? _requestSize(http.BaseRequest request) {
    if (!TugboatReplay.isCapturingNetworkBytes) return null;
    try {
      final length = request.contentLength;
      return length == null
          ? null
          : TugboatNetworkBodySize.contentLength(length);
    } catch (_) {
      return null;
    }
  }

  /// The call finishes at the headers, so a body of undeclared length has no
  /// size: counting it would mean reading the caller's stream.
  TugboatNetworkBodySize? _responseSize(
    http.BaseRequest request,
    http.StreamedResponse response,
  ) {
    if (!TugboatReplay.isCapturingNetworkBytes) return null;
    return TugboatNetworkBodySize.ofResponse(
      method: request.method,
      statusCode: response.statusCode,
      contentLength: response.contentLength,
    );
  }

  /// True while an outer [TugboatHttpClient] is recording this same call.
  bool _isMarkedByOuterClient(http.BaseRequest request) {
    try {
      final mark = Zone.current[_markKey];
      return mark is (String, Uri) &&
          mark.$1 == request.method &&
          mark.$2 == request.url;
    } catch (_) {
      return false;
    }
  }

  TugboatNetworkCall? _begin(http.BaseRequest request) {
    try {
      if (!TugboatReplay.isAcceptingEvidence) return null;
      final controller = TugboatReplay.controller;
      final session = controller?.session;
      final route = routeResolver(request.url);
      if (session == null ||
          !identical(controller, TugboatReplay.controller) ||
          !identical(session, controller?.session)) {
        return null;
      }
      return TugboatReplay.beginNetworkCall(
        method: request.method,
        route: route,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void close() => _inner.close();
}
