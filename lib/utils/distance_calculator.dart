import 'package:latlong2/latlong.dart';

/// GPS 좌표 간 거리 계산 유틸리티
/// Haversine 공식 사용
class DistanceCalculator {
  static final Distance _distance = const Distance();

  /// 두 GPS 좌표 간의 거리를 미터 단위로 계산
  ///
  /// [lat1]: 첫 번째 위치의 위도
  /// [lng1]: 첫 번째 위치의 경도
  /// [lat2]: 두 번째 위치의 위도
  /// [lng2]: 두 번째 위치의 경도
  ///
  /// Returns: 거리 (미터)
  static double calculateDistance(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final point1 = LatLng(lat1, lng1);
    final point2 = LatLng(lat2, lng2);

    return _distance.as(LengthUnit.Meter, point1, point2);
  }

  /// 특정 위치가 중심점으로부터 반경 내에 있는지 확인
  ///
  /// [centerLat]: 중심점 위도
  /// [centerLng]: 중심점 경도
  /// [targetLat]: 대상 위치 위도
  /// [targetLng]: 대상 위치 경도
  /// [radiusMeter]: 반경 (미터)
  ///
  /// Returns: 반경 내에 있으면 true
  static bool isWithinRadius(
    double centerLat,
    double centerLng,
    double targetLat,
    double targetLng,
    int radiusMeter,
  ) {
    final distance = calculateDistance(
      centerLat,
      centerLng,
      targetLat,
      targetLng,
    );

    return distance <= radiusMeter;
  }

  /// 이동 속도 계산 (km/h)
  ///
  /// [lat1]: 시작 위치 위도
  /// [lng1]: 시작 위치 경도
  /// [lat2]: 종료 위치 위도
  /// [lng2]: 종료 위치 경도
  /// [timeDiffSeconds]: 시간 차이 (초)
  ///
  /// Returns: 속도 (km/h)
  static double calculateSpeed(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
    int timeDiffSeconds,
  ) {
    if (timeDiffSeconds == 0) return 0.0;

    final distanceMeter = calculateDistance(lat1, lng1, lat2, lng2);
    final distanceKm = distanceMeter / 1000;
    final timeHours = timeDiffSeconds / 3600;

    return distanceKm / timeHours;
  }

  /// 비정상적인 이동 속도인지 확인
  ///
  /// GPS 스푸핑 및 순간이동 감지
  /// 일반적인 달리기 속도: ~20km/h
  /// 자전거: ~30km/h
  /// 임계값: 50km/h (안전 여유 포함)
  ///
  /// Returns: 비정상적이면 true
  static bool isAbnormalSpeed(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
    int timeDiffSeconds,
  ) {
    const double maxSpeedKmh = 50.0;
    final speed = calculateSpeed(lat1, lng1, lat2, lng2, timeDiffSeconds);
    return speed > maxSpeedKmh;
  }
}
