import 'package:shelf/shelf.dart';

class VoiceHandler {
  VoiceHandler();

  // POST /voice/<roomId>/send
  // DEPRECATED: Use Firebase Realtime Database directly!
  // Ref: Direct_Location_Sync_Guide.md
  Future<Response> sendVoiceMessage(Request request, String roomId) async {
    return Response(410,
        body:
            'DEPRECATED: Connect directly to Firebase Realtime Database (voice_chat/$roomId).');
  }
}
