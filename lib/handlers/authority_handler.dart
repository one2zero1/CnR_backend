import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../services/realtime_service.dart';
import '../models/room_model.dart';

/// Authority 관련 API 핸들러
/// 의 권한 기능 (강퇴, 역할 변경, 규칙 수정 등) 처리
class AuthorityHandler {
  final RealtimeService _realtimeService;

  AuthorityHandler(this._realtimeService);

  /// POST /authority/<roomId>/kick
  /// 방장이 특정 유저를 강제 퇴장
  /// Request: { "host_id": "...", "target_user_id": "..." }
  Future<Response> kickUser(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final hostId = data['host_id'] as String?;
      final targetUserId = data['target_user_id'] as String?;

      if (hostId == null || targetUserId == null) {
        return Response.badRequest(
            body: jsonEncode({'error': 'Missing host_id or target_user_id'}));
      }

      final room = await _realtimeService.getRoomData(roomId);
      if (room == null)
        return Response.notFound(jsonEncode({'error': 'Room not found'}));

      // 권한 확인
      if (room.sessionInfo.hostId != hostId) {
        return Response.forbidden(
            jsonEncode({'error': 'Only host can kick users'}));
      }

      // 방장 자신을 강퇴 불가
      if (hostId == targetUserId) {
        return Response.badRequest(
            body: jsonEncode({'error': 'Cannot kick yourself'}));
      }

      // 대상 유저 존재 확인
      if (!room.participants.containsKey(targetUserId)) {
        return Response.notFound(
            jsonEncode({'error': 'Target user not found in room'}));
      }

      await _realtimeService.kickParticipant(
          roomId: roomId, userId: targetUserId);

      return Response.ok(
          jsonEncode({'success': true, 'message': 'User kicked'}));
    } catch (e) {
      print('Error in kickUser: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }

  /// POST /authority/<roomId>/role
  /// 방장이 특정 유저의 역할(팀)을 강제 변경
  /// Request: { "host_id": "...", "target_user_id": "...", "new_role": "police" | "thief" }
  Future<Response> forceChangeRole(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final hostId = data['host_id'] as String?;
      final targetUserId = data['target_user_id'] as String?;
      final newRole = data['new_role'] as String?;

      if (hostId == null || targetUserId == null || newRole == null) {
        return Response.badRequest(
            body: jsonEncode({'error': 'Missing parameters'}));
      }

      if (newRole != 'police' && newRole != 'thief') {
        return Response.badRequest(
            body:
                jsonEncode({'error': 'Invalid role. Must be police or thief'}));
      }

      final room = await _realtimeService.getRoomData(roomId);
      if (room == null)
        return Response.notFound(jsonEncode({'error': 'Room not found'}));

      if (room.sessionInfo.hostId != hostId) {
        return Response.forbidden(
            jsonEncode({'error': 'Only host can change roles'}));
      }

      if (!room.participants.containsKey(targetUserId)) {
        return Response.notFound(
            jsonEncode({'error': 'Target user not found in room'}));
      }

      await _realtimeService.updateParticipantTeam(
          roomId: roomId, userId: targetUserId, team: newRole);

      return Response.ok(
          jsonEncode({'success': true, 'message': 'Role changed'}));
    } catch (e) {
      print('Error in forceChangeRole: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }

  /// POST /authority/<roomId>/settings
  /// 방장이 방 설정을 변경
  /// Request: { "host_id": "...", "settings": { ... } }
  /// settings 내부는 createRoom의 body와 유사한 구조 (일부 필드만 업데이트 가능)
  Future<Response> updateRoomSettings(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final hostId = data['host_id'] as String?;
      final settings = data['settings'] as Map<String, dynamic>?;

      if (hostId == null || settings == null) {
        return Response.badRequest(
            body: jsonEncode({'error': 'Missing host_id or settings'}));
      }

      final room = await _realtimeService.getRoomData(roomId);
      if (room == null)
        return Response.notFound(jsonEncode({'error': 'Room not found'}));

      if (room.sessionInfo.hostId != hostId) {
        return Response.forbidden(
            jsonEncode({'error': 'Only host can update settings'}));
      }

      // 기존 Rules를 가져와서 업데이트 (Deep Copy or manual update)
      // 여기서는 간단히 모델을 재생성하여 덮어쓰는 방식 사용 (null 변환 주의)
      // 실제로는 Patch 방식이 좋으나, 간편하게 재생성
      final currentRules = room.gameSystemRules;

      final updatedRules = GameSystemRules(
        gameDurationSec: settings['game_duration_sec'] as int? ??
            currentRules.gameDurationSec,
        minPlayers: settings['min_players'] as int? ?? currentRules.minPlayers,
        maxPlayers: settings['max_players'] as int? ?? currentRules.maxPlayers,
        activityBoundary: ActivityBoundary(
          centerLat: settings['center_lat'] as double? ??
              currentRules.activityBoundary.centerLat,
          centerLng: settings['center_lng'] as double? ??
              currentRules.activityBoundary.centerLng,
          radiusMeter: settings['radius_meter'] as int? ??
              currentRules.activityBoundary.radiusMeter,
          alertOnExit: settings['alert_on_exit'] as bool? ??
              currentRules.activityBoundary.alertOnExit,
        ),
        prisonLocation: PrisonLocation(
          lat: settings['prison_lat'] as double? ??
              currentRules.prisonLocation.lat,
          lng: settings['prison_lng'] as double? ??
              currentRules.prisonLocation.lng,
          radiusMeter: settings['prison_radius_meter'] as int? ??
              currentRules.prisonLocation.radiusMeter,
        ),
        locationPolicy: LocationPolicy(
          revealMode: settings['reveal_mode'] as String? ??
              currentRules.locationPolicy.revealMode,
          isGpsHighAccuracy: settings['is_gps_high_accuracy'] as bool? ??
              currentRules.locationPolicy.isGpsHighAccuracy,
          policeCanSeeThieves: settings['police_can_see_thieves'] as bool? ??
              currentRules.locationPolicy.policeCanSeeThieves,
          thievesCanSeePolice: settings['thieves_can_see_police'] as bool? ??
              currentRules.locationPolicy.thievesCanSeePolice,
          revealIntervalSec: settings['reveal_interval_sec'] as int? ??
              currentRules.locationPolicy.revealIntervalSec,
        ),
        captureRules: CaptureRules(
          triggerDistanceMeter: settings['capture_distance_meter'] as int? ??
              currentRules.captureRules.triggerDistanceMeter,
          requireButtonPress: settings['require_button_press'] as bool? ??
              currentRules.captureRules.requireButtonPress,
          captureCooldownSec: settings['capture_cooldown_sec'] as int? ??
              currentRules.captureRules.captureCooldownSec,
          validateOnServer: settings['validate_on_server'] as bool? ??
              currentRules.captureRules.validateOnServer,
        ),
        releaseRules: ReleaseRules(
          triggerDistanceMeter: settings['release_distance_meter'] as int? ??
              currentRules.releaseRules.triggerDistanceMeter,
          releaseDurationSec: settings['release_duration_sec'] as int? ??
              currentRules.releaseRules.releaseDurationSec,
          interruptible: settings['interruptible'] as bool? ??
              currentRules.releaseRules.interruptible,
          interruptDistanceMeter:
              settings['interrupt_distance_meter'] as int? ??
                  currentRules.releaseRules.interruptDistanceMeter,
        ),
        victoryConditions: currentRules.victoryConditions, // 보통 승리 조건은 잘 안 바꿈
      );

      await _realtimeService.updateGameRules(roomId, updatedRules);

      return Response.ok(jsonEncode({
        'success': true,
        'message': 'Room settings updated',
        'rules': updatedRules.toMap()
      }));
    } catch (e) {
      print('Error in updateRoomSettings: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }
}
