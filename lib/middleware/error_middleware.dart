import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../utils/validator.dart';

/// 전역 에러 핸들링 미들웨어
///
/// 모든 예외를 캐치하여 일관된 형식의 에러 응답 반환
Middleware errorMiddleware() {
  return (Handler innerHandler) {
    return (Request request) async {
      try {
        return await innerHandler(request);
      } on ValidationException catch (e) {
        // 입력 검증 실패
        return Response.badRequest(
          body: jsonEncode({
            'error': 'Validation failed',
            'message': e.message,
          }),
          headers: {'Content-Type': 'application/json'},
        );
      } on FormatException catch (e) {
        // JSON 파싱 실패
        return Response.badRequest(
          body: jsonEncode({
            'error': 'Invalid request format',
            'message': e.message,
          }),
          headers: {'Content-Type': 'application/json'},
        );
      } catch (e, stackTrace) {
        // 예상치 못한 에러
        print('Unexpected error: $e');
        print('Stack trace: $stackTrace');

        return Response.internalServerError(
          body: jsonEncode({
            'error': 'Internal server error',
            'message': 'An unexpected error occurred',
          }),
          headers: {'Content-Type': 'application/json'},
        );
      }
    };
  };
}
