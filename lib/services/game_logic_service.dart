import '../services/realtime_service.dart';
import '../utils/distance_calculator.dart';

/// 게임 로직 서비스
/// 승리 조건 확인, 검거/구출 유효성 검증, 경계 이탈 확인, 비정상 속도 감지
class GameLogicService {
  final RealtimeService _realtimeService;

  // 게임 규칙 상수 (서버 측 강제 적용)
  static const int captureDistanceMeter = 5;
  static const int captureCooldownSec = 3;
  static const int releaseDistanceMeter = 10;
  static const int releaseDurationSec = 5;
  static const int releaseInterruptDistanceMeter = 15;
  static const double maxSpeedKmh = 50.0;

  GameLogicService(this._realtimeService);

  /// 승리 조건 확인
  ///
  /// Returns: { game_over: bool, winner_team: String? }
  ///
  /// 승리 조건:
  /// - 경찰 승리: 모든 도둑 검거
  /// - 도둑 승리: 제한 시간 종료 + 생존 도둑 1명 이상
  Future<Map<String, dynamic>> checkVictoryConditions(String roomId) async {
    final room = await _realtimeService.getRoomData(roomId);
    if (room == null) {
      throw Exception('Room not found');
    }

    // 게임이 진행 중이 아니면 체크하지 않음
    if (room.sessionInfo.status != 'playing') {
      return {'game_over': false, 'winner_team': null};
    }

    // 도둑 상태 조회
    final thievesStatus = await _realtimeService.getThievesStatus(roomId);
    final totalThieves = thievesStatus['total'] ?? 0;
    final capturedThieves = thievesStatus['captured'] ?? 0;
    final aliveThieves = thievesStatus['alive'] ?? 0;

    // 경찰 승리: 모든 도둑 검거
    if (totalThieves > 0 && capturedThieves == totalThieves) {
      print('✅ Police victory: All thieves captured');
      return {'game_over': true, 'winner_team': 'police'};
    }

    // 도둑 승리: 제한 시간 종료
    final now = DateTime.now();
    if (now.isAfter(room.sessionInfo.expiresAt)) {
      if (aliveThieves > 0) {
        print('✅ Thief victory: Time expired with $aliveThieves thieves alive');
        return {'game_over': true, 'winner_team': 'thief'};
      } else {
        // 시간 종료했지만 생존 도둑이 없으면 경찰 승리
        print('✅ Police victory: Time expired with no thieves alive');
        return {'game_over': true, 'winner_team': 'police'};
      }
    }

    // 게임 진행 중
    return {'game_over': false, 'winner_team': null};
  }

  /// 검거 유효성 검증
  ///
  /// [policeId]: 경찰 사용자 ID
  /// [thiefId]: 도둑 사용자 ID
  /// [roomId]: 방 ID
  ///
  /// Returns: { valid: bool, reason: String }
  ///
  /// 검증 사항:
  /// - 거리 5m 이내
  /// - 쿨다운 3초 확인
  /// - 도둑이 이미 검거되지 않았는지
  Future<Map<String, dynamic>> validateCapture({
    required String policeId,
    required String thiefId,
    required String roomId,
  }) async {
    // 1. 방 데이터 조회
    final room = await _realtimeService.getRoomData(roomId);
    if (room == null) {
      return {'valid': false, 'reason': 'Room not found'};
    }

    // 2. 게임 상태 확인
    if (room.sessionInfo.status != 'playing') {
      return {'valid': false, 'reason': 'Game is not in playing status'};
    }

    // 3. 플레이어 위치 조회
    final policeLocation = await _realtimeService.getPlayerLocation(
      roomId: roomId,
      userId: policeId,
    );

    final thiefLocation = await _realtimeService.getPlayerLocation(
      roomId: roomId,
      userId: thiefId,
    );

    if (policeLocation == null || thiefLocation == null) {
      return {'valid': false, 'reason': 'Player location not found'};
    }

    // 4. 게임 모드에 따른 검증 분기
    if (room.gameSystemRules.gameMode == 'qr') {
      // QR Mode: Client Trust (Skip validation)
      // _lastCaptureTime (cooldown) logic could still be useful for rate limiting, but for now we trust the client.
      _lastCaptureTime['$roomId:$policeId'] =
          DateTime.now().millisecondsSinceEpoch; // Just track logic
      return {'valid': true, 'reason': 'Valid capture (QR Mode)'};
    }

    // --- Basic Mode Validation (Distance & Cooldown) ---

    // Distance Calculation
    final distance = DistanceCalculator.calculateDistance(
      policeLocation['lat']!,
      policeLocation['lng']!,
      thiefLocation['lat']!,
      thiefLocation['lng']!,
    );

    if (distance > room.gameSystemRules.captureRules.triggerDistanceMeter) {
      return {
        'valid': false,
        'reason':
            'Distance too far: ${distance.toStringAsFixed(1)}m (max: ${room.gameSystemRules.captureRules.triggerDistanceMeter}m)'
      };
    }

    // Cooldown Check
    final cooldownKey = '$roomId:$policeId';
    final lastCaptureTime = _lastCaptureTime[cooldownKey];
    final now = DateTime.now().millisecondsSinceEpoch;

    if (lastCaptureTime != null) {
      final timeSinceLastCapture = (now - lastCaptureTime) / 1000;
      if (timeSinceLastCapture <
          room.gameSystemRules.captureRules.captureCooldownSec) {
        return {
          'valid': false,
          'reason':
              'Capture cooldown active: ${(room.gameSystemRules.captureRules.captureCooldownSec - timeSinceLastCapture).toStringAsFixed(1)}s remaining'
        };
      }
    }

    // Already Captured Check
    final allLocations = await _realtimeService.getAllPlayersLocation(roomId);
    final thiefData = allLocations[thiefId];
    if (thiefData != null) {
      final state = thiefData['state'] as Map<dynamic, dynamic>?;
      final isCaptured = state?['status'] == 'captured'; // status check

      if (isCaptured) {
        return {'valid': false, 'reason': 'Thief is already captured'};
      }
    }

    // Update Cooldown
    _lastCaptureTime[cooldownKey] = now;

    return {'valid': true, 'reason': 'Valid capture (Basic Mode)'};
  }

  // Cooldown tracking memory
  final Map<String, int> _lastCaptureTime = {};

  /// 구출 유효성 검증
  Future<Map<String, dynamic>> validateRelease({
    required String thiefId,
    required String capturedThiefId,
    required String roomId,
    required int durationSec,
  }) async {
    // 1. 방 데이터 조회
    final room = await _realtimeService.getRoomData(roomId);
    if (room == null) {
      return {'valid': false, 'reason': 'Room not found'};
    }

    // 2. 게임 상태 확인
    if (room.sessionInfo.status != 'playing') {
      return {'valid': false, 'reason': 'Game is not in playing status'};
    }

    // 3. 게임 모드에 따른 검증 분기
    if (room.gameSystemRules.gameMode == 'qr') {
      // QR Mode: Client Trust (Skip validation)
      return {'valid': true, 'reason': 'Valid release (QR Mode)'};
    }

    // --- Basic Mode Validation (Distance & Time) ---

    // 4. 감옥 위치 확인
    final prisonLocation = room.gameSystemRules.prisonLocation;

    // 5. 구출하는 도둑 위치 조회
    final thiefLocation = await _realtimeService.getPlayerLocation(
      roomId: roomId,
      userId: thiefId,
    );

    if (thiefLocation == null) {
      return {'valid': false, 'reason': 'Thief location not found'};
    }

    // 6. 감옥으로부터 거리 계산
    final distanceFromPrison = DistanceCalculator.calculateDistance(
      prisonLocation.lat,
      prisonLocation.lng,
      thiefLocation['lat']!,
      thiefLocation['lng']!,
    );

    if (distanceFromPrison >
        room.gameSystemRules.releaseRules.triggerDistanceMeter) {
      return {
        'valid': false,
        'reason':
            'Too far from prison: ${distanceFromPrison.toStringAsFixed(1)}m (max: ${room.gameSystemRules.releaseRules.triggerDistanceMeter}m)'
      };
    }

    // 7. 구출 시간 확인
    if (durationSec < room.gameSystemRules.releaseRules.releaseDurationSec) {
      return {
        'valid': false,
        'reason':
            'Not enough time: ${durationSec}s (required: ${room.gameSystemRules.releaseRules.releaseDurationSec}s)'
      };
    }

    // 8. 경찰 방해 확인
    final allLocations = await _realtimeService.getAllPlayersLocation(roomId);

    for (final entry in allLocations.entries) {
      final locationData = entry.value as Map<String, dynamic>;
      final role = locationData['role'] as String?;

      if (role == 'police') {
        final policeLat =
            (locationData['pos']?['lat'] as num?)?.toDouble() ?? 0.0;
        final policeLng =
            (locationData['pos']?['lng'] as num?)?.toDouble() ?? 0.0;

        final distanceFromPolice = DistanceCalculator.calculateDistance(
          thiefLocation['lat']!,
          thiefLocation['lng']!,
          policeLat,
          policeLng,
        );

        if (distanceFromPolice <=
            room.gameSystemRules.releaseRules.interruptDistanceMeter) {
          return {
            'valid': false,
            'reason':
                'Police too close: ${distanceFromPolice.toStringAsFixed(1)}m (max: ${room.gameSystemRules.releaseRules.interruptDistanceMeter}m)'
          };
        }
      }
    }

    return {'valid': true, 'reason': 'Valid release (Basic Mode)'};
  }

  /// 경계 이탈 확인
  ///
  /// [userId]: 사용자 ID
  /// [roomId]: 방 ID
  /// [lat]: 위도
  /// [lng]: 경도
  ///
  /// Returns: { is_within_boundary: bool, distance_from_center: double }
  Future<Map<String, dynamic>> checkBoundaryViolation({
    required String userId,
    required String roomId,
    required double lat,
    required double lng,
  }) async {
    final room = await _realtimeService.getRoomData(roomId);
    if (room == null) {
      throw Exception('Room not found');
    }

    final boundary = room.gameSystemRules.activityBoundary;

    final distanceFromCenter = DistanceCalculator.calculateDistance(
      boundary.centerLat,
      boundary.centerLng,
      lat,
      lng,
    );

    final isWithinBoundary = distanceFromCenter <= boundary.radiusMeter;

    if (!isWithinBoundary && boundary.alertOnExit) {
      print('⚠️  User $userId violated boundary in room $roomId');
      print(
          '   Distance: ${distanceFromCenter.toStringAsFixed(1)}m (max: ${boundary.radiusMeter}m)');
      // FCM 알림 전송 (Task 7에서 구현 예정)
    }

    return {
      'is_within_boundary': isWithinBoundary,
      'distance_from_center': distanceFromCenter,
    };
  }

  /// 비정상 속도 감지
  ///
  /// [userId]: 사용자 ID
  /// [roomId]: 방 ID
  /// [currentLat]: 현재 위도
  /// [currentLng]: 현재 경도
  /// [previousLat]: 이전 위도
  /// [previousLng]: 이전 경도
  /// [timeDiffSec]: 시간 차이 (초)
  ///
  /// Returns: { abnormal: bool, speed_kmh: double }
  ///
  /// 50km/h 초과 감지 (GPS 스푸핑 방지)
  Map<String, dynamic> detectAbnormalSpeed({
    required String userId,
    required String roomId,
    required double currentLat,
    required double currentLng,
    required double previousLat,
    required double previousLng,
    required double timeDiffSec,
  }) {
    if (timeDiffSec <= 0) {
      return {'abnormal': false, 'speed_kmh': 0.0};
    }

    final distance = DistanceCalculator.calculateDistance(
      previousLat,
      previousLng,
      currentLat,
      currentLng,
    );

    // 속도 계산 (km/h)
    final speedKmh = (distance / 1000.0) / (timeDiffSec / 3600.0);

    final isAbnormal = speedKmh > maxSpeedKmh;

    if (isAbnormal) {
      print('⚠️  Abnormal speed detected for user $userId in room $roomId');
      print(
          '   Speed: ${speedKmh.toStringAsFixed(1)} km/h (max: $maxSpeedKmh km/h)');
      print(
          '   Distance: ${distance.toStringAsFixed(1)}m in ${timeDiffSec.toStringAsFixed(1)}s');
      // 추후 3회 연속 초과 시 경고/제재 로직 추가 가능
    }

    return {
      'abnormal': isAbnormal,
      'speed_kmh': speedKmh,
    };
  }
}
