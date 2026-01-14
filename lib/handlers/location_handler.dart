import 'package:shelf/shelf.dart';

/// Location 관련 API 핸들러
/// GPS 위치 업데이트, 플레이어 위치 조회, 경계 체크
class LocationHandler {
  LocationHandler();

  /// POST /location/:roomId/update
  /// DEPRECATED: Use Firebase Realtime Database directly!
  Future<Response> updateLocation(Request request, String roomId) async {
    return Response(410,
        body:
            'DEPRECATED: Write directly to Firebase Realtime Database (live_status/$roomId).');
  }

  /// GET /location/:roomId/players
  /// DEPRECATED: Use Firebase Realtime Database directly!
  Future<Response> getAllPlayersLocation(Request request, String roomId) async {
    return Response(410,
        body:
            'DEPRECATED: Monitor Firebase Realtime Database (live_status/$roomId).');
  }

  /// POST /location/:roomId/check-boundary
  /// DEPRECATED: Implement boundary check on client side!
  Future<Response> checkBoundary(Request request, String roomId) async {
    return Response(410,
        body:
            'DEPRECATED: Calculate distance on the client using Center Point data.');
  }
}
