import 'dart:convert';
import 'package:shelf/shelf.dart';

/// 자세한 로깅을 위한 커스텀 미들웨어 (JSON Formatter)
Middleware detailedLogger() {
  return (Handler innerHandler) {
    return (Request request) async {
      final startTime = DateTime.now();

      // Request Body Reading
      var requestBody = '';
      try {
        requestBody = await request.readAsString();
      } catch (e) {
        requestBody = '[Error reading body: $e]';
      }

      // Re-create request with body
      final newRequest = request.change(body: requestBody);

      try {
        final response = await innerHandler(newRequest);

        // Response Body Reading
        var responseBody = '';
        try {
          responseBody = await response.readAsString();
        } catch (e) {
          responseBody = '[Error reading response body: $e]';
        }

        final duration = DateTime.now().difference(startTime).inMilliseconds;

        // Structured Logging
        final logEntry = {
          'timestamp': DateTime.now().toIso8601String(),
          'severity': response.statusCode >= 500
              ? 'ERROR'
              : (response.statusCode >= 400 ? 'WARNING' : 'INFO'),
          'httpRequest': {
            'requestMethod': request.method,
            'requestUrl': request.url.toString(),
            'status': response.statusCode,
            'latency': '${duration / 1000}s',
            'userAgent': request.headers['user-agent'],
            'remoteIp': request.headers['x-forwarded-for']
          },
          'jsonPayload': {
            'request_body': _tryParseJson(requestBody),
            'response_body': _tryParseJson(responseBody),
          }
        };

        print(jsonEncode(logEntry));

        return response.change(body: responseBody);
      } catch (e, stackTrace) {
        final duration = DateTime.now().difference(startTime).inMilliseconds;
        final errorLog = {
          'timestamp': DateTime.now().toIso8601String(),
          'severity': 'ERROR',
          'httpRequest': {
            'requestMethod': request.method,
            'requestUrl': request.url.toString(),
            'latency': '${duration / 1000}s',
          },
          'error': '$e',
          'stackTrace': '$stackTrace',
          'jsonPayload': {
            'request_body': _tryParseJson(requestBody),
          }
        };
        print(jsonEncode(errorLog));
        rethrow;
      }
    };
  };
}

dynamic _tryParseJson(String body) {
  if (body.isEmpty) return null;
  try {
    return jsonDecode(body);
  } catch (e) {
    return body;
  }
}
