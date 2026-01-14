import 'dart:async';
import '../services/realtime_service.dart';
import '../handlers/result_handler.dart';

class CronService {
  final RealtimeService _realtimeService;
  final ResultHandler _resultHandler;
  Timer? _timer;

  // Check every 30 seconds (For Voice TTL)
  static const Duration _checkInterval = Duration(seconds: 30);

  CronService(this._realtimeService, this._resultHandler);

  void start() {
    print(
        '⏰ CronService started. Interval: ${_checkInterval.inSeconds} seconds');
    _timer = Timer.periodic(_checkInterval, (timer) async {
      await checkExpiredSessions();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    print('⏰ CronService stopped.');
  }

  Future<void> checkExpiredSessions() async {
    print('🔍 CronService: Checking for expired sessions & voice TTL...');
    try {
      // Optimized: Fetch IDs first (Shallow), then metadata only
      final roomIds = await _realtimeService.getRoomIds();
      final now = DateTime.now();

      for (final roomId in roomIds) {
        final room = await _realtimeService.getRoomMetadata(roomId);
        if (room == null) continue;

        // 1. Smart Session Cleanup
        // 1-A. Waiting Status: 20분 이상 방치된 경우 삭제 (유령방)
        if (room.sessionInfo.status == 'waiting') {
          // createdAt이 없는 경우(기존 방)는 expiresAt 등을 참고하거나 즉시 삭제될 수 있음.
          // 여기서는 RoomModel에서 createdAt fallback을 DateTime.now()로 했으므로,
          // 서버 재시작 시점부터 20분을 셀 수 있음. (기존 데이터 호환)
          final createdAt = room.sessionInfo.createdAt;
          final diff = now.difference(createdAt);

          if (diff.inMinutes >= 20) {
            print(
                '🗑️ CronService: Room ${room.roomId} (waiting) is older than 20 mins ($diff). Cleaning up...');
            await _cleanupRoom(room, 'Ghost Room (Timeout)');
          }
        }
        // 1-B. Playing Status: 게임 시간 + 10분 초과 시 삭제
        else if (room.sessionInfo.status == 'playing') {
          final startedAt = room.sessionInfo.startedAt;
          final gameDuration = room.gameSystemRules.gameDurationSec;

          if (startedAt != null) {
            final endTime = startedAt.add(Duration(seconds: gameDuration));
            // 게임 종료 예정 시간 + 10분 여유
            final cleanupTime = endTime.add(Duration(minutes: 10));

            if (now.isAfter(cleanupTime)) {
              print(
                  '🗑️ CronService: Room ${room.roomId} (playing) exceeded duration. Cleaning up...');
              await _cleanupRoom(room, 'Game Finished (Timeout)');
            }
          } else {
            // startedAt이 없는데 playing 상태? (예외 케이스)
            // 기존 expiresAt을 fallback으로 사용
            if (room.sessionInfo.expiresAt.isBefore(now)) {
              print(
                  '🗑️ CronService: Room ${room.roomId} (playing, no startedAt) expired. Cleaning up...');
              await _cleanupRoom(room, 'Game Finished (Timeout - Legacy)');
            }
          }
        }
        // 1-C. Ended Status (Soft End): 종료 후 10분 경과 시 삭제
        else if (room.sessionInfo.status == 'ended') {
          final forceEnd = room.sessionInfo.forceEnd;
          // forceEnd가 없으면 바로 삭제하거나 default time 사용
          // 여기서는 RoomModel 구조상 forceEnd가 필수 아님. SessionInfo parsing 확인
          // SessionInfo.forceEnd is nullable.
          // forceEnd.endedAt 사용

          final endedAt = forceEnd?.endedAt ?? DateTime.now(); // Fallback
          final diff = now.difference(endedAt);

          if (diff.inMinutes >= 10) {
            print(
                '🗑️ CronService: Room ${room.roomId} (ended) is older than 10 mins ($diff). Cleaning up...');
            await _cleanupRoom(room, 'Game Ended (Persistence Timeout)');
          }
        }
        // 1-D. Other Status (force_ended, cleaning, etc.) -> 즉시 삭제 대상
        else if (room.sessionInfo.status == 'force_ended' ||
            room.sessionInfo.status == 'cleaning') {
          // 이미 종료된 방이 남아있다면 정리
          await _cleanupRoom(room, 'Already Ended');
        }

        // 2. Voice Message Cleanup (30s TTL)
        try {
          // 5초 이상 된 무전 메시지 삭제 (Short TTL) - Optimized internal query
          await _realtimeService.deleteOldVoiceMessages(room.roomId, 5);
        } catch (e) {
          print(
              '⚠️ CronService: Failed to cleanup voice for room ${room.roomId}: $e');
        }
      }
    } catch (e) {
      print('❌ CronService: Error checking expired sessions: $e');
    }
  }

  Future<void> _cleanupRoom(dynamic room, String reason) async {
    try {
      await _resultHandler.archiveGame(room.roomId, 'none', reason);
      print(
          '✅ CronService: Room ${room.roomId} archived/deleted. Reason: $reason');
    } catch (e) {
      print('❌ CronService: Failed to archive room ${room.roomId}: $e');
    }
  }
}
