/// 입력 데이터 검증 유틸리티
class Validator {
  /// 방 PIN 코드 검증
  ///
  /// 규칙: 6자리 영문 대문자 + 숫자
  /// 예: ABC123, XYZ789
  static bool isValidRoomPin(String pin) {
    if (pin.length != 6) return false;
    return RegExp(r'^[A-Z0-9]{6}$').hasMatch(pin);
  }

  /// 닉네임 검증
  ///
  /// 규칙: 2-20자, 한글/영문/숫자만 허용
  static bool isValidNickname(String nickname) {
    if (nickname.length < 2 || nickname.length > 20) return false;
    return RegExp(r'^[가-힣a-zA-Z0-9]+$').hasMatch(nickname);
  }

  /// 팀 선택 검증
  ///
  /// 규칙: police, thief, unassigned 중 하나
  static bool isValidTeam(String team) {
    return ['police', 'thief', 'unassigned'].contains(team);
  }

  /// 게임 상태 검증
  ///
  /// 규칙: waiting, playing, cleaning, force_ended 중 하나
  static bool isValidGameStatus(String status) {
    return ['waiting', 'playing', 'cleaning', 'force_ended'].contains(status);
  }

  /// GPS 좌표 검증
  ///
  /// 위도: -90 ~ 90
  /// 경도: -180 ~ 180
  static bool isValidCoordinates(double lat, double lng) {
    return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
  }

  /// 게임 시간 검증
  ///
  /// 규칙: 5분(300초) ~ 2시간(7200초)
  static bool isValidGameDuration(int durationSec) {
    return durationSec >= 300 && durationSec <= 7200;
  }

  /// 플레이어 수 검증
  ///
  /// 규칙: 최소 2명, 최대 50명
  static bool isValidPlayerCount(int count) {
    return count >= 2 && count <= 50;
  }

  /// 활동 반경 검증
  ///
  /// 규칙: 50m ~ 5000m (5km)
  static bool isValidRadius(int radiusMeter) {
    return radiusMeter >= 50 && radiusMeter <= 5000;
  }
}

/// 검증 실패 시 발생하는 예외
class ValidationException implements Exception {
  final String message;

  ValidationException(this.message);

  @override
  String toString() => 'ValidationException: $message';
}
