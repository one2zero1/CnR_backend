import 'package:shelf/shelf.dart';

/// 채팅 관련 API 핸들러
class ChatHandler {
  ChatHandler();

  /// POST /chat/<roomId>/send
  /// DEPRECATED: Use Firebase Realtime Database directly!
  Future<Response> sendMessage(Request request, String roomId) async {
    return Response(410,
        body:
            'DEPRECATED: Connect directly to Firebase Realtime Database (chat_messages/$roomId).');
  }
}
