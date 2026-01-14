import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import '../config/firebase_config.dart';
import '../services/realtime_service.dart';

class NotificationHandler {
  final RealtimeService _realtimeService;

  NotificationHandler(this._realtimeService);

  // POST /notifications/broadcast
  // Body: { "room_id": "...", "message": "...", "type": "info|warning|error" }
  Future<Response> broadcastAlert(Request request) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final roomId = data['room_id'] as String?;
      final message = data['message'] as String?;
      final type = data['type'] as String? ?? 'info';

      if (roomId == null || message == null) {
        return Response.badRequest(
            body: jsonEncode({'error': 'room_id and message are required'}));
      }

      await sendInGameAlert(roomId, message, type: type);
      return Response.ok(jsonEncode({'success': true}));
    } catch (e) {
      print('Error in broadcastAlert: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }

  /// 인게임 알림 전송 (내부 호출용)
  Future<void> sendInGameAlert(String roomId, String message,
      {String type = 'info'}) async {
    final notification = {
      'message': message,
      'type': type,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    await _realtimeService.sendNotification(roomId, notification);
    print('📢 Alert sent to room $roomId: $message ($type)');
  }

  /// FCM 푸시 알림 전송 (HTTP v1 API)
  ///
  /// [tokens]: 수신 디바이스 토큰 목록
  Future<void> sendPushNotification({
    required List<String> tokens,
    required String title,
    required String body,
    Map<String, String>? data,
  }) async {
    if (tokens.isEmpty) return;

    final accessToken = await FirebaseConfig.getAccessToken();
    final projectId = FirebaseConfig.projectId;
    final url = Uri.parse(
        'https://fcm.googleapis.com/v1/projects/$projectId/messages:send');

    for (final token in tokens) {
      try {
        final message = {
          'message': {
            'token': token,
            'notification': {
              'title': title,
              'body': body,
            },
            if (data != null) 'data': data,
          }
        };

        final response = await http.post(
          url,
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(message),
        );

        if (response.statusCode >= 400) {
          print(
              '❌ Failed to send FCM to $token: ${response.statusCode} - ${response.body}');
        }
      } catch (e) {
        print('❌ Error sending FCM to $token: $e');
      }
    }
  }
}
