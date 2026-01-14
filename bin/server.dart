import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:dotenv/dotenv.dart';

import '../lib/middleware/logging_middleware.dart';
import '../lib/config/firebase_config.dart';
import '../lib/middleware/error_middleware.dart';
import '../lib/services/realtime_service.dart';
import '../lib/services/firestore_service.dart';
import '../lib/services/game_logic_service.dart';
import '../lib/handlers/room_handler.dart';
import '../lib/handlers/location_handler.dart';
import '../lib/handlers/game_handler.dart';
import '../lib/handlers/authority_handler.dart';
import '../lib/handlers/chat_handler.dart';
import '../lib/handlers/voice_handler.dart';
import '../lib/handlers/result_handler.dart';
import '../lib/handlers/member_handler.dart';
import '../lib/handlers/notification_handler.dart';
import '../lib/services/cron_service.dart';

// Initialize services
final _realtimeService = RealtimeService();
final _firestoreService = FirestoreService();
final _resultHandler = ResultHandler(_realtimeService, _firestoreService);
final _cronService = CronService(_realtimeService, _resultHandler);
final _memberHandler = MemberHandler(_firestoreService);
final _gameLogicService = GameLogicService(_realtimeService);
final _roomHandler =
    RoomHandler(_realtimeService, _cronService, _firestoreService);
final _locationHandler = LocationHandler();
final _notificationHandler = NotificationHandler(_realtimeService);
final _gameHandler =
    GameHandler(_realtimeService, _gameLogicService, _notificationHandler);
final _authorityHandler = AuthorityHandler(_realtimeService);
final _chatHandler = ChatHandler();
final _voiceHandler = VoiceHandler();

// Configure routes.
final _router = Router()
  ..get('/', _rootHandler)
  ..get('/health', _healthHandler)
  ..get('/echo/<message>', _echoHandler)
  // Room endpoints
  ..post('/rooms/create', _roomHandler.createRoom)
  ..post('/rooms/join', _roomHandler.joinRoom)
  ..post('/rooms/<roomId>/team',
      (Request req, String roomId) => _roomHandler.updateTeam(req, roomId))
  ..post('/rooms/<roomId>/ready',
      (Request req, String roomId) => _roomHandler.updateReady(req, roomId))
  ..post('/rooms/<roomId>/start',
      (Request req, String roomId) => _roomHandler.startGame(req, roomId))
  ..post('/rooms/<roomId>/end',
      (Request req, String roomId) => _roomHandler.endGame(req, roomId))
  ..post('/rooms/<roomId>/reset',
      (Request req, String roomId) => _roomHandler.resetGame(req, roomId))
  ..get('/rooms/<roomId>',
      (Request req, String roomId) => _roomHandler.getRoomInfo(req, roomId))
  ..delete('/rooms/<roomId>/leave',
      (Request req, String roomId) => _roomHandler.leaveRoom(req, roomId))
  // Location endpoints
  ..post(
      '/location/<roomId>/update',
      (Request req, String roomId) =>
          _locationHandler.updateLocation(req, roomId))
  ..get(
      '/location/<roomId>/players',
      (Request req, String roomId) =>
          _locationHandler.getAllPlayersLocation(req, roomId))
  ..post(
      '/location/<roomId>/check-boundary',
      (Request req, String roomId) =>
          _locationHandler.checkBoundary(req, roomId))
  // Game endpoints
  ..post('/game/<roomId>/capture',
      (Request req, String roomId) => _gameHandler.captureThief(req, roomId))
  ..post('/game/<roomId>/release',
      (Request req, String roomId) => _gameHandler.releaseThief(req, roomId))
  ..post('/game/<roomId>/ping',
      (Request req, String roomId) => _gameHandler.pingConnection(req, roomId))
  ..get('/game/<roomId>/status',
      (Request req, String roomId) => _gameHandler.getGameStatus(req, roomId))
  ..post('/game/<roomId>/check-victory',
      (Request req, String roomId) => _gameHandler.checkVictory(req, roomId))
  ..post(
      '/game/<roomId>/archive',
      (Request req, String roomId) =>
          _resultHandler.archiveGameRequest(req, roomId))
  // Member endpoints
  ..get('/members/<uid>',
      (Request req, String uid) => _memberHandler.getMember(req, uid))
  ..post('/members/<uid>/manner',
      (Request req, String uid) => _memberHandler.updateMannerPoint(req, uid))
  ..post('/members/<uid>/report',
      (Request req, String uid) => _memberHandler.reportMember(req, uid))
  // Notification endpoints
  ..post('/notifications/broadcast', _notificationHandler.broadcastAlert)
  // Authority endpoints
  ..post('/authority/<roomId>/kick',
      (Request req, String roomId) => _authorityHandler.kickUser(req, roomId))
  ..post(
      '/authority/<roomId>/role',
      (Request req, String roomId) =>
          _authorityHandler.forceChangeRole(req, roomId))
  ..post(
      '/authority/<roomId>/settings',
      (Request req, String roomId) =>
          _authorityHandler.updateRoomSettings(req, roomId))
  // Chat endpoints
  ..post('/chat/<roomId>/send',
      (Request req, String roomId) => _chatHandler.sendMessage(req, roomId))
  // Voice endpoints
  ..post(
      '/voice/<roomId>/send',
      (Request req, String roomId) =>
          _voiceHandler.sendVoiceMessage(req, roomId))
  // Ops endpoints
  ..post('/ops/cleanup', (Request req) async {
    await _cronService.checkExpiredSessions();
    return Response.ok('Cleanup triggered\n');
  });

Response _rootHandler(Request req) {
  return Response.ok('Cops and Robbers API Server\n');
}

Response _healthHandler(Request req) {
  return Response.ok('OK\n');
}

Response _echoHandler(Request request) {
  final message = request.params['message'];
  return Response.ok('$message\n');
}

void main(List<String> args) async {
  print('🚀 Starting Cops and Robbers Server...');

  // .env 파일 로드 (있는 경우)
  try {
    final env = DotEnv();
    env.load(); // 기본적으로 .env 파일을 찾음
    print('📁 Loaded .env file');
  } catch (e) {
    print('ℹ️  No .env file found, using system environment variables');
  }

  // Firebase 초기화
  try {
    await FirebaseConfig.initialize();
  } catch (e) {
    print('❌ Failed to initialize Firebase: $e');
    print(
        '💡 Make sure FIREBASE_SERVICE_ACCOUNT is set in .env file or environment variable');
    exit(1);
  }

  // Use any available host or container IP (usually `0.0.0.0`).
  final ip = InternetAddress.anyIPv4;

  // Start Cron Service
  _cronService.start();

  // Configure a pipeline with error handling and logging
  // Configure a pipeline with error handling and logging
  final handler = Pipeline()
      .addMiddleware(detailedLogger())
      .addMiddleware(errorMiddleware())
      .addHandler(_router.call);

  // For running in containers, we respect the PORT environment variable.
  final port = int.parse(Platform.environment['PORT'] ?? '8080');
  final server = await serve(handler, ip, port);

  print('✅ Server listening on port ${server.port}');
  print('📍 http://localhost:${server.port}');
}
