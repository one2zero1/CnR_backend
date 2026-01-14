import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../services/realtime_service.dart';
import '../services/firestore_service.dart';
import '../models/room_model.dart';
import '../models/game_history_model.dart';

/// 게임 결과 처리 및 아카이빙 핸들러
class ResultHandler {
  final RealtimeService _realtimeService;
  final FirestoreService _firestoreService;

  ResultHandler(this._realtimeService, this._firestoreService);

  /// POST /game/<roomId>/archive
  /// 게임 결과 저장 및 방 삭제
  /// Request: { "win_team": "...", "win_reason": "..." }
  Future<Response> archiveGameRequest(Request request, String roomId) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;

      final winningTeam = data['win_team'] as String?;
      final winReason = data['win_reason'] as String?;

      if (winningTeam == null || winReason == null) {
        return Response.badRequest(
            body: jsonEncode({'error': 'Missing win_team or win_reason'}));
      }

      await archiveGame(roomId, winningTeam, winReason);

      return Response.ok(
          jsonEncode({'success': true, 'message': 'Game archived'}));
    } catch (e) {
      print('Error in archiveGameRequest: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }

  /// 실제 아카이빙 로직
  Future<void> archiveGame(
      String roomId, String winningTeam, String winReason) async {
    // 1. 방 정보 가져오기
    final room = await _realtimeService.getRoomData(roomId);
    if (room == null) {
      print('⚠️ Room $roomId not found for archiving');
      return;
    }

    // 2. GameHistory 생성
    // 시작 시간은 임의로 현재 - duration으로 계산 (정확한 기록이 없다면)
    // 실제로는 RoomModel에 startedAt이 있으면 좋음. 없으면 expiresAt - duration - buffer 등을 통해 추정
    // 여기서는 RoomModel에 startedAt 필드가 없으므로, 현재 시간을 종료 시간으로 하고,
    // gameDurationSec을 이용해 역산하거나, 0으로 설정
    // TODO: 추후 RoomModel에 startedAt 필드 추가 권장

    final endedAt = DateTime.now();
    // 임시: 시작 시간은 종료 시간 30분 전으로 가정 (기록이 없을 경우)
    final startedAt = endedAt.subtract(Duration(minutes: 30));
    final durationSec = endedAt.difference(startedAt).inSeconds;

    // 참여자 결과 생성 (간소화된 로직)
    final participantResults = <GameParticipantResult>[];
    room.participants.forEach((userId, participant) {
      final isWinner = (participant.team == winningTeam);

      participantResults.add(GameParticipantResult(
        userId: userId,
        nickname: participant.nickname,
        team: participant.team,
        isWinner: isWinner,
        score: isWinner ? 100 : 50, // 임시 점수 로직
        isMvp: false, // MVP 로직 추후 구현
      ));
    });

    final history = GameHistory(
      roomId: roomId,
      hostId: room.sessionInfo.hostId,
      winningTeam: winningTeam,
      winReason: winReason,
      startedAt: startedAt,
      endedAt: endedAt,
      durationSec: durationSec,
      centerLat: room.gameSystemRules.activityBoundary.centerLat,
      centerLng: room.gameSystemRules.activityBoundary.centerLng,
      participants: participantResults,
    );

    // 3. Firestore에 저장
    try {
      // gameId는 roomId와 동일하게 사용
      await _firestoreService.saveGameHistory(roomId, history);

      // 3.1 참여자 전적 업데이트
      for (var p in participantResults) {
        // TODO: live_status에서 distance, step count 등을 가져와서 distance에 합산해야 함.
        // 현재는 0.0으로 설정.
        await _firestoreService.updateUserGameStats(
          uid: p.userId,
          isPolice: p.team == 'police',
          won: p.isWinner,
          distance: 0.0,
        );
      }
    } catch (e) {
      print('❌ Failed to save game history or stats: $e');
      // 실패해도 방 삭제는 진행할지 결정 필요. 여기서는 진행.
    }

    // 4. Realtime DB 방 삭제 (Clean up)
    await _realtimeService.deleteRoom(roomId);

    print('✅ Game archiving completed for $roomId');
  }
}
