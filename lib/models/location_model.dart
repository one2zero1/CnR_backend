/// GPS 위치 정보 모델
/// CnR.json > realtime_db_live_data > node_live_status > pos
class LocationModel {
  final double lat;
  final double lng;
  final DateTime timestamp;

  LocationModel({
    required this.lat,
    required this.lng,
    required this.timestamp,
  });

  /// Realtime DB 데이터를 LocationModel로 변환
  factory LocationModel.fromRealtimeDB(Map<String, dynamic> data) {
    return LocationModel(
      lat: (data['lat'] as num).toDouble(),
      lng: (data['lng'] as num).toDouble(),
      timestamp: DateTime.now(),
    );
  }

  /// LocationModel을 Realtime DB 데이터로 변환
  Map<String, dynamic> toRealtimeDB() {
    return {
      'lat': lat,
      'lng': lng,
    };
  }

  /// 두 위치 간의 거리를 계산 (미터 단위)
  double distanceTo(LocationModel other) {
    // latlong2 패키지를 사용한 거리 계산은 utils에서 처리
    // 여기서는 간단한 유클리드 거리로 근사
    const double earthRadiusKm = 6371.0;
    final dLat = _toRadians(other.lat - lat);
    final dLng = _toRadians(other.lng - lng);

    final a = (dLat / 2).abs() * (dLat / 2).abs() +
        lat.abs() * other.lat.abs() * (dLng / 2).abs() * (dLng / 2).abs();
    final c = 2 * a.abs();

    return earthRadiusKm * c * 1000; // km to meter
  }

  double _toRadians(double degree) {
    return degree * 3.141592653589793 / 180.0;
  }
}
