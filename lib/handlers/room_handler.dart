import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../services/realtime_service.dart';
import '../models/room_model.dart';

import '../services/cron_service.dart';
import '../services/firestore_service.dart';

/// Room 관련 API 핸들러
/// 방 생성, 입장, 팀 배정, 게임 시작/종료 등
class RoomHandler {
  final RealtimeService _realtimeService;
  final CronService _cronService;
  final FirestoreService _firestoreService;

  RoomHandler(this._realtimeService, this._cronService, this._firestoreService);

  /// POST /rooms/create - 방 생성
  ///
  /// Request: {
  ///   host_id: String,
  ///   game_duration_sec: int,
  ///   min_players: int,
  ///   max_players: int,
  ///   police_thief_ratio: String,
  ///   location_policy: String,
  ///   capture_distance_meter: int,
  ///   release_duration_sec: int,
  ///   ...
  /// }
  /// Response: { room_id, pin_code, expires_at }
  Future<Response> createRoom(Request request) async {
    try {
      // 0. Lazy Cleanup: 새로운 방 생성 요청이 들어올 때, 만료된 방들을 청소한다.
      await _cronService.checkExpiredSessions();

      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      // 필수 필드 검증
      final hostId = data['host_id'] as String?;
      if (hostId == null || hostId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'host_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // GameSystemRules 생성
      final gameRules = GameSystemRules(
        gameDurationSec: data['game_duration_sec'] as int? ?? 1800,
        minPlayers: data['min_players'] as int? ?? 1,
        maxPlayers: data['max_players'] as int? ?? 20,
        policeCount: data['police_count'] as int? ?? 1,
        roleAssignmentMode: data['role_assignment_mode'] as String? ??
            'host', // host, user, random
        activityBoundary: ActivityBoundary(
          centerLat: data['center_lat'] as double? ?? 37.5665,
          centerLng: data['center_lng'] as double? ?? 126.9780,
          radiusMeter: data['radius_meter'] as int? ?? 1000,
          alertOnExit: data['alert_on_exit'] as bool? ?? true,
        ),
        prisonLocation: PrisonLocation(
          lat: data['prison_lat'] as double? ?? 37.5665,
          lng: data['prison_lng'] as double? ?? 126.9780,
          radiusMeter: data['prison_radius_meter'] as int? ?? 20,
        ),
        locationPolicy: LocationPolicy(
          revealMode: data['reveal_mode'] as String? ?? 'always',
          revealIntervalSec: data['reveal_interval_sec'] as int?,
          isGpsHighAccuracy: data['is_gps_high_accuracy'] as bool? ?? true,
          policeCanSeeThieves: data['police_can_see_thieves'] as bool? ?? true,
          thievesCanSeePolice: data['thieves_can_see_police'] as bool? ?? false,
        ),
        captureRules: CaptureRules(
          triggerDistanceMeter: data['capture_distance_meter'] as int? ?? 5,
          requireButtonPress: data['require_button_press'] as bool? ?? true,
          captureCooldownSec: data['capture_cooldown_sec'] as int? ?? 3,
          validateOnServer: true,
        ),
        releaseRules: ReleaseRules(
          triggerDistanceMeter: data['release_distance_meter'] as int? ?? 10,
          releaseDurationSec: data['release_duration_sec'] as int? ?? 5,
          interruptible: data['interruptible'] as bool? ?? true,
          interruptDistanceMeter:
              data['interrupt_distance_meter'] as int? ?? 15,
        ),
        victoryConditions: VictoryConditions(
          policeWin: 'all_thieves_captured',
          thiefWin: 'survive_until_time_ends',
        ),
        gameMode: data['game_mode'] as String? ?? 'basic',
      );

      // ConvenienceFeatures 생성 (선택적)
      ConvenienceFeatures? convenienceFeatures;
      if (data['convenience_features'] != null) {
        final features = data['convenience_features'] as Map<String, dynamic>;
        convenienceFeatures = ConvenienceFeatures(
          chatEnabled: features['chat_enabled'] as bool? ?? false,
          voiceChannelId: features['voice_channel_id'] as String?,
        );
      }

      // 방 생성
      final result = await _realtimeService.createRoom(
        hostId: hostId,
        gameRules: gameRules,
        convenienceFeatures: convenienceFeatures,
      );

      return Response.ok(
        jsonEncode(result),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in createRoom: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /rooms/join - 방 입장
  ///
  /// Request: { pin_code: String, user_id: String, nickname: String }
  /// Response: { room_id, session_info, participants }
  Future<Response> joinRoom(Request request) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      // 필수 필드 검증
      final pinCode = data['pin_code'] as String?;
      final userId = data['user_id'] as String?;
      final nickname = data['nickname'] as String?;

      if (pinCode == null || pinCode.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'pin_code is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (nickname == null || nickname.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'nickname is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // PIN 코드로 방 찾기
      final roomId = await _realtimeService.findRoomByPin(pinCode);
      if (roomId == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found with PIN: $pinCode'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 데이터 조회
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room data not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 상태 확인 (waiting 상태에서만 입장 가능)
      if (room.sessionInfo.status != 'waiting') {
        return Response.forbidden(
          jsonEncode({'error': 'Room is not accepting new players'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 최대 인원 확인
      if (room.participants.length >= room.gameSystemRules.maxPlayers) {
        return Response.forbidden(
          jsonEncode({'error': 'Room is full'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 입장
      await _realtimeService.joinRoom(
        roomId: roomId,
        userId: userId,
        nickname: nickname,
      );

      // ✅ User Visit Tracking
      try {
        final room = await _realtimeService.getRoomData(roomId);
        if (room != null) {
          final centerLat = room.gameSystemRules.activityBoundary.centerLat;
          final centerLng = room.gameSystemRules.activityBoundary.centerLng;
          await _firestoreService.recordUserVisit(userId, nickname,
              lat: centerLat, lng: centerLng);
        }
      } catch (e) {
        print('⚠️ Failed to record user visit: $e');
      }

      // 업데이트된 방 데이터 조회
      final updatedRoom = await _realtimeService.getRoomData(roomId);

      return Response.ok(
        jsonEncode({
          'room_id': roomId,
          'session_info': updatedRoom!.sessionInfo.toMap(),
          'participants': updatedRoom.participants.map(
            (key, value) => MapEntry(key, value.toMap()),
          ),
        }),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in joinRoom: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /rooms/:roomId/team - 팀 선택
  ///
  /// Request: { user_id: String, team: "police" | "thief" }
  /// Response: { success: true }
  Future<Response> updateTeam(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final userId = data['user_id'] as String?;
      final team = data['team'] as String?;

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (team == null || (team != 'police' && team != 'thief')) {
        return Response.badRequest(
          body: jsonEncode({'error': 'team must be "police" or "thief"'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 존재 확인
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 참가자 확인
      if (!room.participants.containsKey(userId)) {
        return Response.forbidden(
          jsonEncode({'error': 'User is not in this room'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 팀 업데이트
      await _realtimeService.updateParticipantTeam(
        roomId: roomId,
        userId: userId,
        team: team,
      );

      return Response.ok(
        jsonEncode({'success': true}),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in updateTeam: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /rooms/:roomId/ready - 준비 상태 변경
  ///
  /// Request: { user_id: String, ready: bool }
  /// Response: { success: true }
  Future<Response> updateReady(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final userId = data['user_id'] as String?;
      final ready = data['ready'] as bool?;

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (ready == null) {
        return Response.badRequest(
          body: jsonEncode({'error': 'ready field is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 존재 확인
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 참가자 확인
      if (!room.participants.containsKey(userId)) {
        return Response.forbidden(
          jsonEncode({'error': 'User is not in this room'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 준비 상태 업데이트
      await _realtimeService.updateParticipantReady(
        roomId: roomId,
        userId: userId,
        ready: ready,
      );

      return Response.ok(
        jsonEncode({'success': true}),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in updateReady: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /rooms/:roomId/start - 게임 시작 (호스트만)
  ///
  /// Request: { user_id: String }
  /// Response: { success: true, started_at: int }
  Future<Response> startGame(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final userId = data['user_id'] as String?;

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 존재 확인
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 호스트 권한 확인
      if (room.sessionInfo.hostId != userId) {
        return Response.forbidden(
          jsonEncode({'error': 'Only the host can start the game'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 최소 인원 확인 (테스트를 위해 제한 해제)
      // if (room.participants.length < room.gameSystemRules.minPlayers) {
      //   return Response.badRequest(
      //     body: jsonEncode({
      //       'error': 'Not enough players. Minimum: ${room.gameSystemRules.minPlayers}, Current: ${room.participants.length}'
      //     }),
      //     headers: {'Content-Type': 'application/json'},
      //   );
      // }

      // 최소 1명은 있어야 함
      if (room.participants.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'No players in the room'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 모든 플레이어 준비 상태 확인
      final notReadyPlayers = room.participants.entries
          .where((entry) => !entry.value.ready)
          .map((entry) => entry.value.nickname)
          .toList();

      if (notReadyPlayers.isNotEmpty) {
        return Response.badRequest(
          body: jsonEncode({
            'error': 'Not all players are ready',
            'not_ready_players': notReadyPlayers,
          }),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // Random Role Assignment Logic
      if (room.gameSystemRules.roleAssignmentMode == 'random') {
        print('🎲 Randomly assigning roles...');
        final participants = room.participants.keys.toList();
        participants.shuffle();

        final policeCount = room.gameSystemRules.policeCount;
        int assignedPolice = 0;

        for (final uid in participants) {
          final team = (assignedPolice < policeCount) ? 'police' : 'thief';
          if (team == 'police') assignedPolice++;

          await _realtimeService.updateParticipantTeam(
            roomId: roomId,
            userId: uid,
            team: team,
          );
        }
        print('✅ Roles assigned: $policeCount Police, Rest Thieves');
      } else {
        // 기존 Manual/User Assignment 모드일 때: 최소 1명의 경찰이 있는지 확인
        final policeCount =
            room.participants.values.where((p) => p.team == 'police').length;

        if (policeCount == 0) {
          return Response.badRequest(
            body: jsonEncode({
              'error': 'At least one police is required to start the game',
            }),
            headers: {'Content-Type': 'application/json'},
          );
        }
      }

      // 게임 시작
      await _realtimeService.updateRoomStatus(
        roomId: roomId,
        status: 'playing',
      );

      final startedAt = DateTime.now().millisecondsSinceEpoch;

      return Response.ok(
        jsonEncode({
          'success': true,
          'started_at': startedAt,
        }),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in startGame: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /rooms/:roomId/end - 게임 강제 종료 (호스트만)
  ///
  /// Request: { user_id: String, reason: String }
  /// Response: { success: true }
  Future<Response> endGame(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final userId = data['user_id'] as String?;
      final reason = data['reason'] as String? ?? 'Host ended the game';

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 존재 확인
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 호스트 권한 확인
      if (room.sessionInfo.hostId != userId) {
        return Response.forbidden(
          jsonEncode({'error': 'Only the host can end the game'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 현재 방 상태 확인 (room 객체는 이미 위에서 가져왔으므로 재사용)
      // 로직 분기: 대기방 vs 진행중
      if (room.sessionInfo.status == 'waiting') {
        // Case 1: 대기방에서의 종료 -> 데이터 완전 삭제 (Hard Delete)
        await _realtimeService.deleteRoom(roomId);
        print('🗑️ Room $roomId deleted by host from waiting state.');

        return Response.ok(
          jsonEncode({'success': true, 'message': 'Room deleted (Hard End)'}),
          headers: {'Content-Type': 'application/json'},
        );
      } else {
        // Case 2 & 3: 진행 중 종료 -> 상태 변경 및 유지 (Soft End - 10분 유예)
        // 게임 강제 종료 (Soft End - 10분 유예)
        // final now = DateTime.now().millisecondsSinceEpoch; // Not used in this logic path
        await _realtimeService.updateRoomStatus(
            roomId: roomId, status: 'ended'); // Update status to ended

        await _realtimeService.recordGameEnd(
          roomId: roomId,
          endedBy: userId,
          reason: reason,
        );

        print(
            '✅ Game ended by host (Soft End). Room: $roomId, Reason: $reason');

        return Response.ok(
          jsonEncode({'success': true, 'message': 'Game ended (Soft End)'}),
          headers: {'Content-Type': 'application/json'},
        );
      }
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in endGame: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /rooms/:roomId/reset - 게임 다시하기 (호스트만)
  ///
  /// Request: { user_id: String }
  /// Response: { success: true }
  Future<Response> resetGame(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;
      final userId = data['user_id'] as String?;

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (room.sessionInfo.hostId != userId) {
        return Response.forbidden(
          jsonEncode({'error': 'Only the host can reset the game'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 게임 상태 초기화
      await _realtimeService.resetRoomState(roomId);

      return Response.ok(
        jsonEncode({'success': true, 'message': 'Game reset to waiting'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in resetGame: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// GET /rooms/:roomId
  /// DEPRECATED: Use Firebase Realtime Database directly!
  Future<Response> getRoomInfo(Request request, String roomId) async {
    return Response(410,
        body:
            'DEPRECATED: Connect directly to Firebase Realtime Database (rooms/$roomId).');
  }

  /// DELETE /rooms/:roomId/leave - 방 나가기
  ///
  /// Request: { user_id: String }
  /// Response: { success: true }
  Future<Response> leaveRoom(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final userId = data['user_id'] as String?;

      if (userId == null || userId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'user_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 존재 확인
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 참가자 확인
      if (!room.participants.containsKey(userId)) {
        return Response.badRequest(
          body: jsonEncode({'error': 'User is not in this room'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 방 나가기
      await _realtimeService.leaveRoom(
        roomId: roomId,
        userId: userId,
      );

      // 호스트가 나갔고, 다른 참가자가 없으면 방 삭제
      if (room.sessionInfo.hostId == userId) {
        final updatedRoom = await _realtimeService.getRoomData(roomId);
        if (updatedRoom == null || updatedRoom.participants.isEmpty) {
          await _realtimeService.deleteRoom(roomId);
          print('Room deleted because host left and no participants remain');
        }
      }

      return Response.ok(
        jsonEncode({'success': true}),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in leaveRoom: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }
}
