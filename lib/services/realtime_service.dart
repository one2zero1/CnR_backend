import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../config/firebase_config.dart';
import '../models/room_model.dart';

/// Firebase Realtime Database와 상호작용하는 서비스 (REST API 버전)
/// 실시간 위치 데이터 및 게임 세션 관리
class RealtimeService {
  final String _baseUrl;

  // 캐싱된 토큰과 만료 시간 (단순 구현)
  String? _accessToken;
  DateTime? _tokenExpiry;

  RealtimeService() : _baseUrl = FirebaseConfig.databaseUrl;

  /// 인증 토큰 가져오기 (필요 시 갱신)
  Future<String> _getToken() async {
    if (_accessToken == null ||
        _tokenExpiry == null ||
        DateTime.now().isAfter(_tokenExpiry!)) {
      _accessToken = await FirebaseConfig.getAccessToken();
      // 토큰 유효기간을 안전하게 55분으로 잡음 (보통 1시간)
      _tokenExpiry = DateTime.now().add(Duration(minutes: 55));
    }
    return _accessToken!;
  }

  /// REST API PUT 요청 (데이터 덮어쓰기)
  Future<void> _put(String path, dynamic data) async {
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/$path.json?access_token=$token');

    final response = await http.put(
      url,
      body: jsonEncode(data),
    );

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to PUT $path: ${response.statusCode} - ${response.body}');
    }
  }

  /// REST API PATCH 요청 (데이터 부분 업데이트)
  Future<void> _patch(String path, Map<String, dynamic> data) async {
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/$path.json?access_token=$token');

    final response = await http.patch(
      url,
      body: jsonEncode(data),
    );

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to PATCH $path: ${response.statusCode} - ${response.body}');
    }
  }

  /// REST API GET 요청 (데이터 조회)
  Future<dynamic> _get(String path) async {
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/$path.json?access_token=$token');

    final response = await http.get(url);

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to GET $path: ${response.statusCode} - ${response.body}');
    }

    if (response.body == 'null') return null;
    return jsonDecode(response.body);
  }

  /// REST API DELETE 요청 (데이터 삭제)
  Future<void> _delete(String path) async {
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/$path.json?access_token=$token');

    final response = await http.delete(url);

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to DELETE $path: ${response.statusCode} - ${response.body}');
    }
  }

  // ============================================
  // 방 관리 (Room Management)
  // ============================================

  /// 방 생성 및 6자리 PIN 발급
  Future<Map<String, dynamic>> createRoom({
    required String hostId,
    required GameSystemRules gameRules,
    ConvenienceFeatures? convenienceFeatures,
  }) async {
    final pinCode = _generatePinCode();
    final roomId =
        'room_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';

    final expiresAt = DateTime.now().add(
      Duration(seconds: gameRules.gameDurationSec + 600),
    );

    final sessionInfo = SessionInfo(
      status: 'waiting',
      hostId: hostId,
      expiresAt: expiresAt,
      createdAt: DateTime.now(),
      pinCode: pinCode,
    );

    final roomData = RoomModel(
      roomId: roomId,
      sessionInfo: sessionInfo,
      participants: {},
      gameSystemRules: gameRules,
      convenienceFeatures: convenienceFeatures,
    );

    // REST API로 저장
    await _put('rooms/$roomId', roomData.toRealtimeDB());

    print('✅ Room created: $roomId with PIN: $pinCode');

    return {
      'room_id': roomId,
      'pin_code': pinCode,
      'expires_at': expiresAt.millisecondsSinceEpoch,
    };
  }

  /// 6자리 PIN 코드 생성
  String _generatePinCode() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random();
    return List.generate(6, (_) => chars[random.nextInt(chars.length)]).join();
  }

  /// PIN 코드로 방 찾기
  Future<String?> findRoomByPin(String pinCode) async {
    // 쿼리 기능을 사용하여 pin_code로 필터링하는 것이 이상적이지만,
    // REST API 쿼리 파라미터 구성이 복잡할 수 있으므로
    // 모든 방의 메타데이터(session_info)만 가져와서 필터링 (방 개수가 적다는 가정)
    // 최적화: rooms.json?shallow=true로 키만 가져오거나, 인덱싱 필요

    // 현재는 단순하게 rooms 전체를 읽지 않고, 구조를 변경하여
    // pin_code -> room_id 매핑 테이블을 만드는 것이 좋으나,
    // 기존 로직을 유지하기 위해 rooms 전체를 조회 (주의: 데이터가 많으면 비효율적)
    // REST API에서는 orderBy 등으로 필터링 가능:
    // https://firebase.google.com/docs/database/rest/retrieve-data#filtering-data

    // 여기서는 일단 단순 구현 (전체 조회 후 필터링 - 프로토타입용)
    final roomsData = await _get('rooms');
    if (roomsData == null) return null;

    final rooms = roomsData as Map<String, dynamic>;
    for (final entry in rooms.entries) {
      final roomData = entry.value as Map<String, dynamic>;
      final sessionInfo = roomData['session_info'];
      if (sessionInfo['pin_code'] == pinCode) {
        return entry.key;
      }
    }
    return null;
  }

  /// 방 입장 및 참가자 추가
  Future<void> joinRoom({
    required String roomId,
    required String userId,
    required String nickname,
  }) async {
    await _put('rooms/$roomId/participants/$userId', {
      'nickname': nickname,
      'ready': false,
      'team': 'thief',
      'joined_at': DateTime.now().millisecondsSinceEpoch,
    });

    await _put('live_status/$roomId/$userId', {
      'pos': {'lat': 0.0, 'lng': 0.0},
      'role': 'thief',
      'state': {
        'status': 'active', // active, captured, released
        'last_status_change': null,
      },
      'connection_state': {
        'status': 'online',
        'last_ping': DateTime.now().millisecondsSinceEpoch,
        'disconnect_at': null,
        'reconnect_grace_period_sec': 180,
      },
    });

    print('✅ User $userId joined room $roomId');
  }

  /// 방 나가기
  Future<void> leaveRoom({
    required String roomId,
    required String userId,
  }) async {
    await _delete('rooms/$roomId/participants/$userId');
    await _delete('live_status/$roomId/$userId');
    print('✅ User $userId left room $roomId');
  }

  // ============================================
  // 방 상태 관리 (Room Status)
  // ============================================

  /// 방 상태 변경
  Future<void> updateRoomStatus({
    required String roomId,
    required String status,
  }) async {
    await _put('rooms/$roomId/session_info/status', status);

    // 게임 시작 시 started_at 기록
    if (status == 'playing') {
      await _put('rooms/$roomId/session_info/started_at',
          DateTime.now().millisecondsSinceEpoch);
    }

    print('✅ Room $roomId status updated to: $status');
  }

  Future<void> recordGameEnd({
    required String roomId,
    required String endedBy,
    required String reason,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;

    // status -> ended
    await _put('rooms/$roomId/session_info/status', 'ended');

    // force_end info
    await _put('rooms/$roomId/session_info/force_end', {
      'ended_by': endedBy,
      'ended_at': now,
      'reason': reason,
    });

    print('✅ Room $roomId recorded as ended by $endedBy');
  }

  /// 방 상태 초기화 (게임 다시하기)
  Future<void> resetRoomState(String roomId) async {
    // 1. Cleanup old game artifacts (Voice/Chat) to prevent ghost playback
    await _delete('voice_chat/$roomId');
    await _delete('chat_messages/$roomId'); // If chat is used
    await _delete('chat/$roomId');

    // 2. live_status 초기화 (Reset but Re-initialize)
    // 기존에는 그냥 삭제만 해서 클라이언트가 상태(Role/Connection)를 잃어버리는 문제 발생.
    // 따라서 참여자 목록을 기반으로 기본 상태를 다시 생성해줘야 함.
    await _delete('live_status/$roomId'); // Clean slate first

    final participantsData = await _get('rooms/$roomId/participants');
    if (participantsData != null) {
      final participants = participantsData as Map<String, dynamic>;
      final participantUpdates = <String, dynamic>{};
      final liveStatusUpdates = <String, dynamic>{};

      participants.forEach((userId, data) {
        // A. Participants Update (Ready 해제)
        participantUpdates['$userId/ready'] = false;
        // 팀(Role)은 유지 (data['team'] 사용 가능하면 좋겠지만, 맵이라 바로 접근 가능)
        final pData = data as Map<String, dynamic>;
        final role = pData['team'] ?? 'thief';

        // B. Re-populate Live Status (Default values)
        liveStatusUpdates[userId] = {
          'pos': {'lat': 0.0, 'lng': 0.0}, // 위치는 초기화 (or maintain if tricky)
          'role': role, // 기존 역할 유지
          'state': {
            'status': 'active', // 다시 활성 상태로
            'last_status_change': null,
          },
          'connection_state': {
            'status': 'online', // 일단 온라인으로 가정 (클라이언트가 핑 보내면 갱신됨)
            'last_ping': DateTime.now().millisecondsSinceEpoch,
            'disconnect_at': null,
            'reconnect_grace_period_sec': 180,
          },
        };
      });

      // Update Participants (Ready = false)
      if (participantUpdates.isNotEmpty) {
        await _patch('rooms/$roomId/participants', participantUpdates);
      }

      // Re-initialize Live Status
      if (liveStatusUpdates.isNotEmpty) {
        await _patch('live_status/$roomId', liveStatusUpdates);
      }
    }

    // 3. session_info 값 초기화
    // created_at을 현재로 갱신하여 'Waiting Timeout' (20분) 로직이
    // 방을 '오래된 유령방'으로 오인하여 즉시 삭제하는 것을 방지함.
    await _patch('rooms/$roomId/session_info', {
      'status': 'waiting',
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'started_at': null,
      'force_end': null, // 종료 정보 삭제
    });

    print(
        '🔄 Room $roomId reset to waiting state (Artifacts cleared, LiveStatus re-init).');
  }

  /// 방 데이터 조회
  Future<RoomModel?> getRoomData(String roomId) async {
    final data = await _get('rooms/$roomId');
    if (data == null) return null;

    return RoomModel.fromRealtimeDB(
      roomId,
      Map<String, dynamic>.from(data),
    );
  }

  /// 방 삭제
  Future<void> deleteRoom(String roomId) async {
    await _delete('rooms/$roomId');
    await _delete('live_status/$roomId');
    await _delete('chat/$roomId');
    await _delete('chat_messages/$roomId');
    await _delete('voice_chat/$roomId');
    print('✅ Room $roomId deleted');
  }

  /// 모든 방 목록 조회 (Legacy - CronService Traffic optimization needed)
  /// DEPRECATED: Use getRoomIds() + getRoomMetadata() instead.
  Future<List<RoomModel>> getAllRooms() async {
    final data = await _get('rooms');
    if (data == null) return [];

    final rooms = <RoomModel>[];
    (data as Map<String, dynamic>).forEach((roomId, roomData) {
      try {
        rooms.add(RoomModel.fromRealtimeDB(
          roomId,
          Map<String, dynamic>.from(roomData),
        ));
      } catch (e) {
        print('⚠️ Failed to parse room $roomId: $e');
      }
    });

    return rooms;
  }

  /// 최적화된 방 목록 조회 1단계: ID 목록만 가져오기 (Shallow Fetch)
  Future<List<String>> getRoomIds() async {
    final token = await _getToken();
    final url =
        Uri.parse('$_baseUrl/rooms.json?access_token=$token&shallow=true');

    final response = await http.get(url);
    if (response.statusCode >= 400) {
      print('⚠️ Failed to fetch room IDs: ${response.statusCode}');
      return [];
    }

    if (response.body == 'null') return [];

    final data = jsonDecode(response.body);
    if (data is Map) {
      return data.keys.cast<String>().toList();
    }
    return [];
  }

  /// 최적화된 방 목록 조회 2단계: 필요한 메타데이터만 부분 조회
  /// participants 제외하고 session_info와 game_system_rules만 가져옴
  Future<RoomModel?> getRoomMetadata(String roomId) async {
    // NOTE: Firebase REST API does not support fetching multiple specific child paths in one GET.
    // So we have to fetch 'session_info' and 'game_system_rules' separately OR
    // fetch the whole room if we think they are the majority of data.
    // However, 'participants' is the heavy part.
    // Let's try to fetch sub-paths concurrently.

    try {
      final results = await Future.wait([
        _get('rooms/$roomId/session_info'),
        _get('rooms/$roomId/game_system_rules'),
        // convenience_features needed? Maybe.
      ]);

      final sessionData = results[0];
      final rulesData = results[1];

      if (sessionData == null || rulesData == null) return null;

      // Construct a partial RoomModel (participants empty)
      // Note: RoomModel requires participants. We will pass empty map.
      // Be careful: this model should ONLY be used for Cron logic check.

      return RoomModel(
        roomId: roomId,
        sessionInfo: SessionInfo.fromMap(sessionData),
        participants: {}, // Empty participants to save bandwidth
        gameSystemRules: GameSystemRules.fromMap(rulesData),
        // convenienceFeatures: ... (not used in cron)
      );
    } catch (e) {
      print('⚠️ Failed to fetch partial room metadata for $roomId: $e');
      return null;
    }
  }

  // ============================================
  // Authority 관련 메서드 (Authority Methods)
  // ============================================

  /// 참가자 강제 퇴장 (Kick)
  Future<void> kickParticipant({
    required String roomId,
    required String userId,
  }) async {
    // participants 목록에서 제거
    await _delete('rooms/$roomId/participants/$userId');
    // live_status에서 제거 (선택적, 깔끔한 정리를 위해)
    await _delete('live_status/$roomId/$userId');

    print('🚫 User $userId kicked from room $roomId');
  }

  /// 게임 규칙 업데이트
  Future<void> updateGameRules(String roomId, GameSystemRules newRules) async {
    // 전체 Rules 덮어쓰기
    await _put('rooms/$roomId/game_system_rules', newRules.toMap());
    print('⚙️ Game rules updated for room $roomId');
  }

  // ============================================
  // Chat 관련 메서드 (Chat Methods)
  // ============================================

  /// 채팅 메시지 추가
  Future<void> addChatMessage(
      String roomId, Map<String, dynamic> messageData) async {
    // push()와 유사한 기능이 필요하지만 REST API에서는 POST로 리스트 추가 가능
    // https://firebase.google.com/docs/database/rest/save-data#section-post
    final token = await _getToken();
    final url = Uri.parse('$_baseUrl/chat/$roomId.json?access_token=$token');

    final response = await http.post(
      url,
      body: jsonEncode(messageData),
    );

    if (response.statusCode >= 400) {
      throw Exception('Failed to post chat message: ${response.statusCode}');
    }
  }

  // ============================================
  // 참가자 관리 (Participant Management)
  // ============================================

  /// 참가자 팀 배정
  Future<void> updateParticipantTeam({
    required String roomId,
    required String userId,
    required String team,
  }) async {
    await _put('rooms/$roomId/participants/$userId/team', team);
    await _put('live_status/$roomId/$userId/role', team);
    print('✅ User $userId team updated to: $team');
  }

  /// 참가자 준비 상태 변경
  Future<void> updateParticipantReady({
    required String roomId,
    required String userId,
    required bool ready,
  }) async {
    await _put('rooms/$roomId/participants/$userId/ready', ready);
    print('✅ User $userId ready status: $ready');
  }

  // ============================================
  // 위치 관리 (Location Management)
  // ============================================

  /// 실시간 GPS 위치 업데이트
  Future<void> updateLocation({
    required String roomId,
    required String userId,
    required double lat,
    required double lng,
  }) async {
    await _put('live_status/$roomId/$userId/pos', {
      'lat': lat,
      'lng': lng,
    });
  }

  /// 플레이어 위치 조회
  Future<Map<String, double>?> getPlayerLocation({
    required String roomId,
    required String userId,
  }) async {
    final pos = await _get('live_status/$roomId/$userId/pos');
    if (pos == null) return null;

    return {
      'lat': (pos['lat'] as num).toDouble(),
      'lng': (pos['lng'] as num).toDouble(),
    };
  }

  /// 모든 플레이어 위치 조회
  Future<Map<String, dynamic>> getAllPlayersLocation(String roomId) async {
    final players = await _get('live_status/$roomId');
    if (players == null) return {};

    final result = <String, dynamic>{};
    (players as Map<String, dynamic>).forEach((userId, data) {
      final mapData = data as Map<String, dynamic>;
      result[userId] = {
        'lat': (mapData['pos']?['lat'] as num?)?.toDouble() ?? 0.0,
        'lng': (mapData['pos']?['lng'] as num?)?.toDouble() ?? 0.0,
        'role': mapData['role'] ?? 'thief',
        'state': mapData['state'] ?? {},
      };
    });

    return result;
  }

  // ============================================
  // 연결 상태 관리 (Connection State)
  // ============================================

  Future<void> updateConnectionState({
    required String roomId,
    required String userId,
    required String status,
  }) async {
    await _patch('live_status/$roomId/$userId/connection_state', {
      'status': status,
      'last_ping': DateTime.now().millisecondsSinceEpoch,
      if (status == 'disconnected')
        'disconnect_at': DateTime.now().millisecondsSinceEpoch,
    });
    print('✅ User $userId connection state: $status');
  }

  Future<void> updatePing({
    required String roomId,
    required String userId,
  }) async {
    await _put('live_status/$roomId/$userId/connection_state/last_ping',
        DateTime.now().millisecondsSinceEpoch);
  }

  // ============================================
  // 게임 상태 관리 (Game State)
  // ============================================

  Future<void> updatePlayerState({
    required String roomId,
    required String userId,
    required String status,
  }) async {
    await _patch('live_status/$roomId/$userId/state', {
      'status': status,
      'last_status_change': DateTime.now().millisecondsSinceEpoch,
    });
    print('✅ User $userId state updated to: $status');
  }

  Future<Map<String, int>> getThievesStatus(String roomId) async {
    final players = await _get('live_status/$roomId');
    if (players == null) return {'total': 0, 'captured': 0, 'alive': 0};

    int totalThieves = 0;
    int capturedThieves = 0;

    (players as Map<String, dynamic>).forEach((_, data) {
      final mapData = data as Map<String, dynamic>;
      if (mapData['role'] == 'thief') {
        totalThieves++;
        if (mapData['state']?['status'] == 'captured') {
          capturedThieves++;
        }
      }
    });

    return {
      'total': totalThieves,
      'captured': capturedThieves,
      'alive': totalThieves - capturedThieves,
    };
  }
  // ============================================
  // Notification 관련 메서드 (Notification Methods)
  // ============================================

  /// 인게임 알림 전송 (In-game Alerts)
  Future<void> sendNotification(
      String roomId, Map<String, dynamic> notificationData) async {
    final token = await _getToken();
    final url =
        Uri.parse('$_baseUrl/notifications/$roomId.json?access_token=$token');

    final response = await http.post(
      url,
      body: jsonEncode(notificationData),
    );

    if (response.statusCode >= 400) {
      throw Exception(
          'Failed to send notification: ${response.statusCode} - ${response.body}');
    }
  }

  /// 무전 메시지 추가 (Voice Message)
  Future<void> addVoiceMessage(
      String roomId, Map<String, dynamic> messageData) async {
    final token = await _getToken();
    final url =
        Uri.parse('$_baseUrl/voice_chat/$roomId.json?access_token=$token');

    final response = await http.post(
      url,
      body: jsonEncode(messageData),
    );

    if (response.statusCode >= 400) {
      throw Exception('Failed to post voice message: ${response.statusCode}');
    }
  }

  /// 오래된 무전 메시지 삭제 (TTL Cleanup) - Optimized
  Future<void> deleteOldVoiceMessages(String roomId, int ttlSeconds) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final threshold = now - (ttlSeconds * 1000);

    // Optimized: Fetch only messages older than threshold
    // Query: orderBy="timestamp"&endAt=threshold
    final token = await _getToken();
    final queryParams = {
      'orderBy': '"timestamp"',
      'endAt': threshold.toString(),
      'access_token': token,
    };

    // REST API Query
    final uri = Uri.parse('$_baseUrl/voice_chat/$roomId.json')
        .replace(queryParameters: queryParams);

    final response = await http.get(uri);

    if (response.statusCode >= 400) {
      print(
          '⚠️ Failed to fetch old voice messages for cleanup: ${response.statusCode} - ${response.body}');
      return;
    }

    if (response.body == 'null') return; // 삭제할 메시지 없음

    final data = jsonDecode(response.body);
    if (data is! Map) return;

    final messages = data as Map<String, dynamic>;
    final updates = <String, dynamic>{};

    messages.forEach((key, _) {
      updates[key] = null; // null을 보내면 삭제됨
    });

    if (updates.isNotEmpty) {
      await _patch('voice_chat/$roomId', updates);
      print(
          '🧹 Cleaned up ${updates.length} expired voice messages in room $roomId');
    }
  }
}
