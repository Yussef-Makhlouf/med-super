import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// Request/response logging, enabled in debug builds only.
class LoggingInterceptor extends Interceptor {
  /// Prevents URI, identifiers and exception text from entering debug logs.
  static const sensitiveRequestKey = 'sensitiveRequest';

  bool _shouldLog(RequestOptions request) =>
      kDebugMode && request.extra[sensitiveRequestKey] != true;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (_shouldLog(options)) {
      debugPrint('→ ${options.method} ${options.uri}');
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (_shouldLog(response.requestOptions)) {
      debugPrint('← ${response.statusCode} ${response.requestOptions.uri}');
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (_shouldLog(err.requestOptions)) {
      debugPrint('✕ ${err.type} ${err.requestOptions.uri}: ${err.message}');
    }
    handler.next(err);
  }
}
