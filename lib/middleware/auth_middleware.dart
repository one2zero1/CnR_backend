import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../config/firebase_config.dart';

/// Firebase Auth 토큰 검증 미들웨어
///
/// Authorization 헤더에서 Bearer 토큰을 추출하여 Firebase Auth로 검증
/// 검증 성공 시 request.context에 'userId' 추가
Middleware authMiddleware() {
  return (Handler innerHandler) {
    return (Request request) async {
      final authHeader = request.headers['authorization'];

      if (authHeader == null || !authHeader.startsWith('Bearer ')) {
        return Response.unauthorized(
          jsonEncode({'error': 'Authorization header missing or invalid'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      final token = authHeader.substring(7); // Remove 'Bearer ' prefix

      try {
        final decodedToken = await FirebaseConfig.auth().verifyIdToken(token);
        // IdToken 객체에서 subject(사용자 ID) 추출
        final userId = decodedToken.claims.subject;

        // request context에 userId 추가
        final updatedRequest = request.change(context: {'userId': userId});

        return await innerHandler(updatedRequest);
      } catch (e) {
        print('Auth token verification failed: $e');
        return Response.forbidden(
          jsonEncode({'error': 'Invalid or expired token'}),
          headers: {'Content-Type': 'application/json'},
        );
      }
    };
  };
}

/// request context에서 userId 추출 헬퍼 함수
String getUserIdFromRequest(Request request) {
  final userId = request.context['userId'];
  if (userId == null || userId is! String) {
    throw Exception('User ID not found in request context');
  }
  return userId;
}
