import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../services/realtime_service.dart';
import '../services/game_logic_service.dart';
import 'notification_handler.dart';

/// Game 관련 API 핸들러
/// 검거, 구출, 연결 상태, 게임 상태 조회
class GameHandler {
  final RealtimeService _realtimeService;
  final GameLogicService _gameLogicService;
  final NotificationHandler _notificationHandler;

  GameHandler(
      this._realtimeService, this._gameLogicService, this._notificationHandler);

  /// POST /game/:roomId/capture - 검거 시도
  ///
  /// Request: { police_id: String, thief_id: String }
  /// Response: { success: bool, captured_at: int? }
  ///
  /// 검증:
  /// - 거리 5m 이내
  /// - 쿨다운 3초 확인
  /// - 도둑이 이미 검거되지 않았는지
  Future<Response> captureThief(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final policeId = data['police_id'] as String?;
      final thiefId = data['thief_id'] as String?;

      if (policeId == null || policeId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'police_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (thiefId == null || thiefId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'thief_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 검거 유효성 검증
      final validation = await _gameLogicService.validateCapture(
        policeId: policeId,
        thiefId: thiefId,
        roomId: roomId,
      );

      if (validation['valid'] != true) {
        return Response.badRequest(
          body: jsonEncode({
            'success': false,
            'error': validation['reason'],
          }),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 검거 상태 업데이트
      // 검거 상태 업데이트
      await _realtimeService.updatePlayerState(
        roomId: roomId,
        userId: thiefId,
        status: 'captured',
      );

      // 검거 알림 전송
      await _notificationHandler.sendInGameAlert(
        roomId,
        'Thief $thiefId has been captured!',
        type: 'warning',
      );

      final capturedAt = DateTime.now().millisecondsSinceEpoch;

      print('✅ Thief $thiefId captured by police $policeId in room $roomId');

      // 승리 조건 확인
      final victoryCheck =
          await _gameLogicService.checkVictoryConditions(roomId);
      if (victoryCheck['game_over'] == true) {
        // 게임 종료 처리 (Soft End)
        await _realtimeService.updateRoomStatus(
          roomId: roomId,
          status: 'ended',
        );

        // 종료 기록 (for 10min retention)
        await _realtimeService.recordGameEnd(
          roomId: roomId,
          endedBy: 'system',
          reason: 'Victory: ${victoryCheck['winner_team']}',
        );

        print(
            '🏆 Game over! Winner: ${victoryCheck['winner_team']} (Soft End)');

        return Response.ok(
          jsonEncode({
            'success': true,
            'captured_at': capturedAt,
            'game_over': true,
            'winner_team': victoryCheck['winner_team'],
          }),
          headers: {'Content-Type': 'application/json'},
        );
      }

      return Response.ok(
        jsonEncode({
          'success': true,
          'captured_at': capturedAt,
        }),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in captureThief: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /game/:roomId/release - 구출 시도
  ///
  /// Request: { thief_id: String, captured_thief_id: String, duration_sec: int }
  /// Response: { success: bool, released: bool }
  ///
  /// 검증:
  /// - 감옥 위치로부터 10m 이내
  /// - 5초 유지 확인
  /// - 경찰 15m 이내 있으면 중단
  Future<Response> releaseThief(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final thiefId = data['thief_id'] as String?;
      final capturedThiefId = data['captured_thief_id']
          as String?; // Optional in QR mode (might scan any QR)
      final durationSec = data['duration_sec'] as int?;

      if (thiefId == null || thiefId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode({'error': 'thief_id is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 0. 방 정보 조회 (모드 확인용)
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(jsonEncode({'error': 'Room not found'}));
      }

      // --- QR Mode: Mass Release ---
      if (room.gameSystemRules.gameMode == 'qr') {
        // QR 모드에서는 capturedThiefId가 필수까지는 아닐 수도 있지만,
        // "구속된 상태의 도둑의 QR을 찍는거야" 라고 했으므로 하나는 찍혀야 함.
        // 하지만 ID가 뭐든간에 "모두" 풀려나는게 핵심.

        // 1. 모든 플레이어 상태 조회
        final allPlayers = await _realtimeService.getAllPlayersLocation(roomId);
        final capturedThieves = <String>[];

        allPlayers.forEach((uid, pData) {
          final state = pData['state'] as Map<dynamic, dynamic>? ?? {};
          final role = pData['role'] as String?;
          if (role == 'thief' && state['status'] == 'captured') {
            capturedThieves.add(uid);
          }
        });

        if (capturedThieves.isEmpty) {
          return Response.ok(jsonEncode({
            'success': true,
            'released': false,
            'message': 'No captured thieves to release.'
          }));
        }

        // 2. 일괄 해방 (Mass Update)
        for (final uid in capturedThieves) {
          await _realtimeService.updatePlayerState(
            roomId: roomId,
            userId: uid,
            status: 'active',
          );
        }

        // 3. 알림 (Mass Notification)
        await _notificationHandler.sendInGameAlert(
          roomId,
          '📢 PRISON BREAK! All ${capturedThieves.length} thieves have been released by $thiefId!',
          type: 'warning',
        );

        print(
            '🔓 Mass release in $roomId: ${capturedThieves.length} thieves freed by $thiefId');

        return Response.ok(
          jsonEncode({
            'success': true,
            'released': true,
            'mode': 'qr',
            'released_count': capturedThieves.length,
          }),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // --- Basic Mode: Single Release ---

      if (capturedThiefId == null || capturedThiefId.isEmpty) {
        return Response.badRequest(
          body: jsonEncode(
              {'error': 'captured_thief_id is required for basic mode'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      if (durationSec == null) {
        return Response.badRequest(
          body: jsonEncode({'error': 'duration_sec is required'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 구출 유효성 검증
      final validation = await _gameLogicService.validateRelease(
        thiefId: thiefId,
        capturedThiefId: capturedThiefId,
        roomId: roomId,
        durationSec: durationSec,
      );

      if (validation['valid'] != true) {
        return Response.ok(
          jsonEncode({
            'success': true,
            'released': false,
            'reason': validation['reason'],
          }),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 구출 상태 업데이트
      await _realtimeService.updatePlayerState(
        roomId: roomId,
        userId: capturedThiefId,
        status: 'active',
      );

      // 구출 알림 전송
      await _notificationHandler.sendInGameAlert(
        roomId,
        'Thief $capturedThiefId has been released!',
        type: 'warning',
      );

      print('✅ Thief $capturedThiefId released by $thiefId in room $roomId');

      return Response.ok(
        jsonEncode({
          'success': true,
          'released': true,
        }),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in releaseThief: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /game/:roomId/ping - 연결 상태 핑
  ///
  /// Request: { user_id: String }
  /// Response: { success: true, last_ping: int }
  ///
  /// 10초마다 클라이언트가 호출해야 함
  Future<Response> pingConnection(Request request, String roomId) async {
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

      // 핑 업데이트
      await _realtimeService.updatePing(
        roomId: roomId,
        userId: userId,
      );

      // 연결 상태를 online으로 업데이트
      await _realtimeService.updateConnectionState(
        roomId: roomId,
        userId: userId,
        status: 'online',
      );

      final lastPing = DateTime.now().millisecondsSinceEpoch;

      return Response.ok(
        jsonEncode({
          'success': true,
          'last_ping': lastPing,
        }),
        headers: {'Content-Type': 'application/json'},
      );
    } on FormatException catch (e) {
      return Response.badRequest(
        body: jsonEncode({'error': 'Invalid JSON format: ${e.message}'}),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in pingConnection: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// GET /game/:roomId/status - 게임 상태 조회
  ///
  /// Response: { status: String, winner_team: String?, captured_thieves: int, alive_thieves: int }
  Future<Response> getGameStatus(Request request, String roomId) async {
    try {
      // 방 데이터 조회
      final room = await _realtimeService.getRoomData(roomId);
      if (room == null) {
        return Response.notFound(
          jsonEncode({'error': 'Room not found'}),
          headers: {'Content-Type': 'application/json'},
        );
      }

      // 도둑 상태 조회
      final thievesStatus = await _realtimeService.getThievesStatus(roomId);

      // 승리 조건 확인
      final victoryCheck =
          await _gameLogicService.checkVictoryConditions(roomId);

      return Response.ok(
        jsonEncode({
          'status': room.sessionInfo.status,
          'winner_team': victoryCheck['winner_team'],
          'game_over': victoryCheck['game_over'],
          'total_thieves': thievesStatus['total'],
          'captured_thieves': thievesStatus['captured'],
          'alive_thieves': thievesStatus['alive'],
        }),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in getGameStatus: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }

  /// POST /game/:roomId/check-victory - 승리 조건 확인
  ///
  /// Response: { game_over: bool, winner_team: String? }
  ///
  /// 로직:
  /// - 경찰 승리: 모든 도둑 검거
  /// - 도둑 승리: 제한 시간 종료 + 생존 도둑 1명 이상
  Future<Response> checkVictory(Request request, String roomId) async {
    try {
      final victoryCheck =
          await _gameLogicService.checkVictoryConditions(roomId);

      // 게임 종료 시 상태 업데이트
      if (victoryCheck['game_over'] == true) {
        // 게임 종료 처리 (Soft End)
        await _realtimeService.updateRoomStatus(
          roomId: roomId,
          status: 'ended',
        );

        // 종료 기록
        await _realtimeService.recordGameEnd(
          roomId: roomId,
          endedBy: 'system',
          reason: 'Victory: ${victoryCheck['winner_team']}',
        );

        print(
            '🏆 Game over in room $roomId! Winner: ${victoryCheck['winner_team']} (Soft End)');
      }

      return Response.ok(
        jsonEncode(victoryCheck),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in checkVictory: $e');
      return Response.internalServerError(
        body: jsonEncode({'error': 'Internal server error'}),
        headers: {'Content-Type': 'application/json'},
      );
    }
  }
}
