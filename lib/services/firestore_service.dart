import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/firebase_config.dart';
import '../models/user_model.dart';
import '../models/game_history_model.dart';

/// Firestore 데이터베이스와 상호작용하는 서비스 (REST API)
class FirestoreService {
  final String _baseUrl;
  final http.Client _client;

  // 캐싱된 토큰과 만료 시간
  String? _accessToken;
  DateTime? _tokenExpiry;

  FirestoreService({http.Client? client, String? accessToken})
      : _client = client ?? http.Client(),
        _accessToken = accessToken,
        _baseUrl =
            'https://firestore.googleapis.com/v1/projects/${FirebaseConfig.projectId}/databases/(default)/documents';

  /// 인증 토큰 가져오기 (필요 시 갱신)
  Future<String> _getToken() async {
    if (_accessToken == null ||
        _tokenExpiry == null ||
        DateTime.now().isAfter(_tokenExpiry!)) {
      _accessToken = await FirebaseConfig.getAccessToken();
      _tokenExpiry = DateTime.now().add(Duration(minutes: 55));
    }
    return _accessToken!;
  }

  /// 게임 히스토리 저장
  Future<void> saveGameHistory(String gameId, GameHistory history) async {
    final token = await _getToken();
    final url = Uri.parse(
        '$_baseUrl/game_history/$gameId?updateMask.fieldPaths=room_id&updateMask.fieldPaths=host_id&updateMask.fieldPaths=winning_team&updateMask.fieldPaths=win_reason&updateMask.fieldPaths=started_at&updateMask.fieldPaths=ended_at&updateMask.fieldPaths=duration_sec&updateMask.fieldPaths=participants');

    final body = {'fields': _toFirestoreMap(history.toMap())};

    final response = await _client.patch(
      url,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to save game history: ${response.statusCode} - ${response.body}');
    }

    print('✅ Game history saved to Firestore: $gameId');
  }

  // --- Helper Methods for Firestore JSON Conversion ---

  Map<String, dynamic> _toFirestoreMap(Map<String, dynamic> map) {
    final fields = <String, dynamic>{};
    map.forEach((key, value) {
      fields[key] = _toFirestoreValue(value);
    });
    return fields;
  }

  Map<String, dynamic> _toFirestoreValue(dynamic value) {
    if (value == null) {
      return {'nullValue': null};
    } else if (value is bool) {
      return {'booleanValue': value};
    } else if (value is int) {
      return {'integerValue': value.toString()};
    } else if (value is double) {
      return {'doubleValue': value};
    } else if (value is String) {
      return {'stringValue': value};
    } else if (value is DateTime) {
      return {'timestampValue': value.toIso8601String()};
    } else if (value is List) {
      return {
        'arrayValue': {
          'values': value.map((e) => _toFirestoreValue(e)).toList()
        }
      };
    } else if (value is Map<String, dynamic>) {
      return {
        'mapValue': {'fields': _toFirestoreMap(value)}
      };
    } else {
      return {'stringValue': value.toString()};
    }
  }

  // --- User Management Methods ---

  /// 사용자 생성 또는 업데이트
  Future<void> saveUser(UserModel user) async {
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/users/${user.uid}'); // Users collection

    final body = {'fields': _toFirestoreMap(user.toFirestore())};

    final response = await _client.patch(
      url,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to save user: ${response.statusCode} - ${response.body}');
    }
  }

  /// 사용자 조회
  Future<UserModel?> getUser(String uid) async {
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/users/$uid');

    final response = await _client.get(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );

    if (response.statusCode == 404) {
      return null;
    }

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to get user: ${response.statusCode} - ${response.body}');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (!data.containsKey('fields')) return null;

    final fields = _fromFirestoreMap(data['fields'] as Map<String, dynamic>);
    return UserModel.fromFirestore(fields);
  }

  /// 사용자 존재 여부 확인
  Future<bool> userExists(String uid) async {
    final user = await getUser(uid);
    return user != null;
  }

  /// 사용자 방문 기록 (최초 생성 또는 업데이트)
  Future<void> recordUserVisit(String uid, String nickname,
      {double? lat, double? lng}) async {
    final user = await getUser(uid);
    final now = DateTime.now();

    if (user == null) {
      // 신규 유저 생성
      final newUser = UserModel(
        uid: uid,
        nickname: nickname,
        createdAt: now,
        lastLoginAt: now,
        lastPlayedLocation:
            (lat != null && lng != null) ? {'lat': lat, 'lng': lng} : null,
      );
      await saveUser(newUser);
      print('✨ New user created: $uid ($nickname)');
    } else {
      // 기존 유저 업데이트 (Login 시간 & 위치)
      final updatedUser = UserModel(
        uid: user.uid,
        nickname: nickname, // 닉네임 변경 반영
        profileImg: user.profileImg,
        mannerPoint: user.mannerPoint,
        createdAt: user.createdAt, // 기존 가입일 유지
        lastLoginAt: now, // 접속 시간 갱신
        lastPlayedLocation: (lat != null && lng != null)
            ? {'lat': lat, 'lng': lng}
            : user.lastPlayedLocation,
        policeWins: user.policeWins,
        policeGamesPlayed: user.policeGamesPlayed,
        thiefWins: user.thiefWins,
        thiefGamesPlayed: user.thiefGamesPlayed,
        reportedCount: user.reportedCount,
        praisedCount: user.praisedCount,
        totalDistance: user.totalDistance,
      );
      await saveUser(updatedUser);
      // print('👤 User visited: $uid'); // 로그 노이즈 방지 위해 주석
    }
  }

  /// 사용자 전적 업데이트 (경찰)
  Future<void> updatePoliceStats(String uid, bool won) async {
    final user = await getUser(uid) ?? UserModel(uid: uid, nickname: 'Unknown');

    final updatedUser = UserModel(
      uid: user.uid,
      nickname: user.nickname,
      profileImg: user.profileImg,
      mannerPoint: user.mannerPoint,
      policeWins: user.policeWins + (won ? 1 : 0),
      policeGamesPlayed: user.policeGamesPlayed + 1,
      thiefWins: user.thiefWins,
      thiefGamesPlayed: user.thiefGamesPlayed,
      reportedCount: user.reportedCount,
      praisedCount: user.praisedCount,
      totalDistance: user.totalDistance,
    );

    await saveUser(updatedUser);
  }

  /// 사용자 전적 업데이트 (도둑)
  Future<void> updateThiefStats(String uid, bool won) async {
    final user = await getUser(uid) ?? UserModel(uid: uid, nickname: 'Unknown');

    final updatedUser = UserModel(
      uid: user.uid,
      nickname: user.nickname,
      profileImg: user.profileImg,
      mannerPoint: user.mannerPoint,
      policeWins: user.policeWins,
      policeGamesPlayed: user.policeGamesPlayed,
      thiefWins: user.thiefWins + (won ? 1 : 0),
      thiefGamesPlayed: user.thiefGamesPlayed + 1,
      reportedCount: user.reportedCount,
      praisedCount: user.praisedCount,
      totalDistance: user.totalDistance,
    );

    await saveUser(updatedUser);
  }

  /// 매너 점수 업데이트
  Future<void> updateMannerPoint(String uid, int delta) async {
    final user = await getUser(uid) ?? UserModel(uid: uid, nickname: 'Unknown');

    final updatedUser = UserModel(
      uid: user.uid,
      nickname: user.nickname,
      profileImg: user.profileImg,
      mannerPoint: user.mannerPoint + delta,
      policeWins: user.policeWins,
      policeGamesPlayed: user.policeGamesPlayed,
      thiefWins: user.thiefWins,
      thiefGamesPlayed: user.thiefGamesPlayed,
      reportedCount: user.reportedCount,
      praisedCount: user.praisedCount,
      totalDistance: user.totalDistance,
    );

    await saveUser(updatedUser);
  }

  /// 신고/칭찬 기록 업데이트
  Future<void> updateReportHistory(String uid, bool isReport) async {
    final user = await getUser(uid) ?? UserModel(uid: uid, nickname: 'Unknown');

    final updatedUser = UserModel(
      uid: user.uid,
      nickname: user.nickname,
      profileImg: user.profileImg,
      mannerPoint: user.mannerPoint,
      policeWins: user.policeWins,
      policeGamesPlayed: user.policeGamesPlayed,
      thiefWins: user.thiefWins,
      thiefGamesPlayed: user.thiefGamesPlayed,
      reportedCount: user.reportedCount + (isReport ? 1 : 0),
      praisedCount: user.praisedCount + (isReport ? 0 : 1),
      totalDistance: user.totalDistance,
    );

    await saveUser(updatedUser);
  }

  /// 게임 결과에 따른 사용자 스탯 종합 업데이트
  Future<void> updateUserGameStats({
    required String uid,
    required bool isPolice,
    required bool won,
    required double distance,
  }) async {
    final user = await getUser(uid) ?? UserModel(uid: uid, nickname: 'Unknown');

    final updatedUser = UserModel(
      uid: user.uid,
      nickname: user.nickname,
      profileImg: user.profileImg,
      mannerPoint: user.mannerPoint,
      policeWins: user.policeWins + ((isPolice && won) ? 1 : 0),
      policeGamesPlayed: user.policeGamesPlayed + (isPolice ? 1 : 0),
      thiefWins: user.thiefWins + ((!isPolice && won) ? 1 : 0),
      thiefGamesPlayed: user.thiefGamesPlayed + (!isPolice ? 1 : 0),
      reportedCount: user.reportedCount,
      praisedCount: user.praisedCount,
      totalDistance: user.totalDistance + distance,
    );

    await saveUser(updatedUser);
  }

  /// 사용자의 게임 히스토리 조회
  Future<List<Map<String, dynamic>>> getUserGameHistory(
    String uid, {
    int limit = 20,
  }) async {
    // TODO: Implement complex query if needed
    return [];
  }

  // --- Helper Methods for Firestore JSON Parsing ---

  Map<String, dynamic> _fromFirestoreMap(Map<String, dynamic> fields) {
    final map = <String, dynamic>{};
    fields.forEach((key, valueMap) {
      map[key] = _fromFirestoreValue(valueMap as Map<String, dynamic>);
    });
    return map;
  }

  dynamic _fromFirestoreValue(Map<String, dynamic> valueMap) {
    if (valueMap.containsKey('nullValue')) return null;
    if (valueMap.containsKey('booleanValue')) return valueMap['booleanValue'];
    if (valueMap.containsKey('integerValue'))
      return int.parse(valueMap['integerValue']);
    if (valueMap.containsKey('doubleValue')) return valueMap['doubleValue'];
    if (valueMap.containsKey('stringValue')) return valueMap['stringValue'];
    if (valueMap.containsKey('timestampValue'))
      return valueMap['timestampValue'];
    if (valueMap.containsKey('arrayValue')) {
      final values = valueMap['arrayValue']['values'] as List<dynamic>?;
      if (values == null) return [];
      return values
          .map((v) => _fromFirestoreValue(v as Map<String, dynamic>))
          .toList();
    }
    if (valueMap.containsKey('mapValue')) {
      final fields = valueMap['mapValue']['fields'] as Map<String, dynamic>?;
      if (fields == null) return {};
      return _fromFirestoreMap(fields);
    }
    return null;
  }
}
