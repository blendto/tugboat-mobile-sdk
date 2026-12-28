import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:tugboat/tugboat.dart';

import 'error_body_url_policy.dart';

/// Host-supplied mapper from a Dio request to a bounded route path.
///
/// May retain dynamic identifier segments. Return `null` or empty to drop the
/// observation.
typedef TugboatDioRouteResolver = String? Function(RequestOptions request);

/// Records one logical Dio request as Tugboat `network_call` evidence.
///
/// Install **after** auth/retry interceptors. Dio runs error interceptors in
/// FIFO order, so retry handlers must run first and recover before this adapter
/// finishes the token. Prefer [install], which appends and rejects duplicate
/// installation on the same [Dio] instance.
///
/// Never records request bodies, successful response bodies, headers, cookies,
/// query parameters, or raw transport error text. With
/// [TugboatReplayConfig.captureNetworkBytes] it reads `Content-Length` and
/// counts received bytes to report body sizes. Bounded JSON/text response
/// bodies are retained only for HTTP error statuses.
///
/// By default every HTTP error body is retained. [errorBodyDenyUrls] and
/// [errorBodyUrls] are opt-in controls over which request URLs may keep one.
/// Each entry is a case-insensitive `host[/path]` glob, for example
/// `api.example.com/v1/accounts/*`. `*` is the only wildcard: in the host part
/// it never spans into the path, in the path part it matches any run of
/// characters. A pattern with no `/` matches that whole host with any path. An
/// empty URL path counts as `/`. Only the host and path of `baseUrl` + `path`
/// are compared: the scheme, port, user-info, query, query parameters and
/// fragment are never inspected, and ports are not matched. A URL matching
/// [errorBodyDenyUrls] never keeps a body; when [errorBodyUrls] is non-null
/// only matching URLs may keep one (an empty list keeps none). Deny wins over
/// allow. A redirected response is checked at its request URL and at every
/// redirect hop (host and path only; hops are resolved one after another, so
/// a relative `Location` is read against the hop before it): any URL matching
/// a deny pattern drops the body, and an allow list must allow every URL. This
/// relies on the HTTP adapter reporting `Response.redirects`; the default IO
/// adapter does, and an adapter that does not only gets the request-URL check.
/// Paths are compared with dot segments resolved and runs of `/` collapsed. An
/// excluded URL still records its method, route, status, outcome and duration,
/// just without the body.
///
/// A pattern is not accepted (an `assert` fails in debug builds, and it never
/// throws while requests run) if it is blank or starts with `/`; contains
/// whitespace, a control or non-ASCII character, `?` or `#`; has `:`, `@`,
/// `[` or `]` in the host (no scheme, port, user-info or IPv6 literal); has one
/// of `[ ] { } | ^ " < >`, a backtick or a backslash in the path (use `%5B`
/// style escapes); has `//` or a `.` or `..` segment in the path; has a `%`
/// not followed by two literal hex digits; or escapes an unreserved character
/// such as `%7E` or `%41` (write it plainly). In release builds an unusable
/// [errorBodyDenyUrls] entry makes the interceptor drop every error body, and
/// an [errorBodyUrls] list with no usable pattern keeps none. An unparseable
/// URL also loses its body while either list is set.
class TugboatDioInterceptor extends Interceptor {
  TugboatDioInterceptor({
    required this.routeResolver,
    List<String> errorBodyDenyUrls = const [],
    List<String>? errorBodyUrls,
  }) : _errorBodyPolicy = ErrorBodyUrlPolicy(
         deny: errorBodyDenyUrls,
         allow: errorBodyUrls,
       );

  static const _extraCallKey = 'tugboat.network_call';

  final TugboatDioRouteResolver routeResolver;
  final ErrorBodyUrlPolicy _errorBodyPolicy;

  /// Installs a single interceptor at the end of [dio]'s chain.
  ///
  /// Returns `false` when a [TugboatDioInterceptor] is already present.
  /// [errorBodyDenyUrls] and [errorBodyUrls] are described on the class.
  static bool install(
    Dio dio, {
    required TugboatDioRouteResolver routeResolver,
    List<String> errorBodyDenyUrls = const [],
    List<String>? errorBodyUrls,
  }) {
    if (dio.interceptors.any((i) => i is TugboatDioInterceptor)) {
      return false;
    }
    dio.interceptors.add(
      TugboatDioInterceptor(
        routeResolver: routeResolver,
        errorBodyDenyUrls: errorBodyDenyUrls,
        errorBodyUrls: errorBodyUrls,
      ),
    );
    return true;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    try {
      _ensureToken(options);
    } catch (_) {
      // Observation failures must never affect host networking.
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final options = response.requestOptions;
    TugboatNetworkCall? call;
    try {
      call = _tokenOf(options);
      final statusCode = response.statusCode;
      call?.complete(
        statusCode: statusCode,
        attemptCount: _attemptCount(options),
        errorResponseBody: _isHttpError(statusCode)
            ? _retainedErrorBody(options, response.data, response)
            : null,
        requestSize: _requestSize(options),
        responseSize: _responseSize(options, response),
      );
    } catch (_) {
    } finally {
      if (call != null) _clearToken(options);
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final options = err.requestOptions;
    TugboatNetworkCall? call;
    try {
      call = _tokenOf(options);
      if (call != null) {
        final statusCode = err.response?.statusCode;
        final attempts = _attemptCount(options);
        if (err.type == DioExceptionType.cancel) {
          call.fail(
            failure: TugboatNetworkFailure.cancelled,
            attemptCount: attempts,
            requestSize: _requestSize(options),
          );
        } else if (err.response != null) {
          // Logical HTTP response was available; retain status without error
          // text, but include its bounded HTTP error response body.
          call.complete(
            statusCode: statusCode,
            attemptCount: attempts,
            errorResponseBody: _retainedErrorBody(
              options,
              err.response?.data,
              err.response,
            ),
            requestSize: _requestSize(options),
            responseSize: _responseSize(options, err.response),
          );
        } else {
          call.fail(
            failure: TugboatNetworkFailure.networkError,
            statusCode: statusCode,
            attemptCount: attempts,
            requestSize: _requestSize(options),
          );
        }
      }
    } catch (_) {
    } finally {
      if (call != null) _clearToken(options);
    }
    handler.next(err);
  }

  bool _isHttpError(int? statusCode) => statusCode != null && statusCode >= 400;

  /// [data] when the request URL, and every redirect hop after it, may keep an
  /// error body, otherwise `null`. Fails closed if a restricted policy
  /// cannot read a URL.
  Object? _retainedErrorBody(
    RequestOptions options,
    Object? data,
    Response<dynamic>? response,
  ) {
    if (_errorBodyPolicy.isUnrestricted) return data;
    try {
      final permitted = _errorBodyPolicy.permits(
        options.baseUrl,
        options.path,
        redirects: _redirectLocations(response),
      );
      return permitted ? data : null;
    } catch (_) {
      return null;
    }
  }

  /// The `location` of every redirect the response went through, in order, or
  /// empty without redirects (or when the adapter does not report them). Each
  /// one can be relative to the previous hop, so the policy resolves the whole
  /// chain. Reading the records directly avoids `Response.realUri`, whose
  /// fallback to `RequestOptions.uri` would serialise query parameters.
  List<Uri> _redirectLocations(Response<dynamic>? response) {
    final redirects = response?.redirects;
    if (redirects == null) return const [];
    return [for (final redirect in redirects) redirect.location];
  }

  void _ensureToken(RequestOptions options) {
    if (!TugboatReplay.isAcceptingEvidence) return;
    final existing = _stateOf(options);
    if (existing != null) {
      existing.attemptCount += 1;
      _countReceivedBytes(options, existing);
      return;
    }
    if (!_mayStartCall(options)) {
      // A host owns this key. Fail open without invoking its resolver or
      // changing metadata that does not belong to this interceptor.
      return;
    }
    final controller = TugboatReplay.controller;
    final session = controller?.session;
    if (controller == null || session == null) return;
    final route = _resolveRoute(options);
    if (!_isCurrentCallOwner(controller, session)) {
      return;
    }

    final trimmed = route?.trim();
    final state = _TugboatDioCallState(
      TugboatReplay.beginNetworkCall(
        method: options.method,
        route: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
      ),
    );
    options.extra[_extraCallKey] = state;
    _countReceivedBytes(options, state);
  }

  /// Counts the response body of this attempt as Dio receives it, through the
  /// request's progress callback, so a response with no `Content-Length`
  /// (chunked, or decompressed by the client) still has a size. No body is
  /// kept or re-encoded. A streamed response finishes its call before its body
  /// is read, so it is not counted.
  void _countReceivedBytes(RequestOptions options, _TugboatDioCallState state) {
    state.receivedBytes = null;
    if (!TugboatReplay.isCapturingNetworkBytes ||
        options.responseType == ResponseType.stream) {
      return;
    }
    final hostCallback = options.onReceiveProgress;
    // A retry can reuse options that already count.
    if (state.progress != null && identical(hostCallback, state.progress)) {
      return;
    }
    state.hostProgress = hostCallback;
    options.onReceiveProgress = state.progress = (received, total) {
      state.receivedBytes = received;
      hostCallback?.call(received, total);
    };
  }

  /// Dio sets `Content-Length` on the options once it has encoded the body.
  TugboatNetworkBodySize? _requestSize(RequestOptions options) {
    if (!TugboatReplay.isCapturingNetworkBytes) return null;
    try {
      final data = options.data;
      if (data == null) return const TugboatNetworkBodySize.measured(0);
      final declared = int.tryParse(
        '${options.headers[Headers.contentLengthHeader]}',
      );
      if (declared != null) {
        return TugboatNetworkBodySize.contentLength(declared);
      }
      return data is Uint8List
          ? TugboatNetworkBodySize.measured(data.length)
          : null;
    } catch (_) {
      return null;
    }
  }

  TugboatNetworkBodySize? _responseSize(
    RequestOptions options,
    Response<dynamic>? response,
  ) {
    if (!TugboatReplay.isCapturingNetworkBytes || response == null) return null;
    try {
      final declared = response.headers[Headers.contentLengthHeader];
      return TugboatNetworkBodySize.ofResponse(
        method: options.method,
        statusCode: response.statusCode,
        contentLength: declared == null || declared.isEmpty
            ? null
            : int.tryParse(declared.first),
        measuredBytes: _stateOf(options)?.receivedBytes,
      );
    } catch (_) {
      return null;
    }
  }

  _TugboatDioCallState? _stateOf(RequestOptions options) {
    final existing = options.extra[_extraCallKey];
    return existing is _TugboatDioCallState ? existing : null;
  }

  bool _mayStartCall(RequestOptions options) =>
      TugboatReplay.isAcceptingEvidence &&
      !options.extra.containsKey(_extraCallKey);

  String? _resolveRoute(RequestOptions options) {
    try {
      return routeResolver(options);
    } catch (_) {
      return null;
    }
  }

  bool _isCurrentCallOwner(Object controller, Object session) =>
      TugboatReplay.isAcceptingEvidence &&
      identical(TugboatReplay.controller, controller) &&
      identical((controller as dynamic).session, session);

  TugboatNetworkCall? _tokenOf(RequestOptions options) {
    final value = options.extra[_extraCallKey];
    return value is _TugboatDioCallState ? value.call : null;
  }

  int? _attemptCount(RequestOptions options) {
    final value = options.extra[_extraCallKey];
    return value is _TugboatDioCallState ? value.attemptCount : null;
  }

  void _clearToken(RequestOptions options) {
    try {
      final state = _stateOf(options);
      if (state == null) return;
      options.extra.remove(_extraCallKey);
      if (state.progress != null &&
          identical(options.onReceiveProgress, state.progress)) {
        options.onReceiveProgress = state.hostProgress;
      }
    } catch (_) {
      // Cleanup must never affect host networking.
    }
  }
}

class _TugboatDioCallState {
  _TugboatDioCallState(this.call);

  final TugboatNetworkCall call;
  int attemptCount = 1;

  /// Body bytes received by the current attempt, null when none were counted.
  int? receivedBytes;

  /// The counting callback on the request, and the host's callback under it.
  ProgressCallback? progress;
  ProgressCallback? hostProgress;
}
