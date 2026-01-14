import 'dart:io';
import 'dart:convert';
import 'package:firebase_admin/firebase_admin.dart';
import 'package:firebase_admin/src/auth/credential.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:dotenv/dotenv.dart';

/// Firebase Admin SDK 초기화 및 인스턴스 관리
/// Firebase Auth, Firestore, Realtime Database, FCM 연결
class FirebaseConfig {
  static bool _initialized = false;
  static String? _serviceAccountPath;
  static App? _app;
  static String? _databaseUrl;
  static String? _projectId;
  static Map<String, dynamic>? _serviceAccountJson;

  /// Firebase Admin SDK 초기화
  ///
  /// 환경 변수 또는 .env 파일에서 Service Account 경로를 읽어 검증
  /// FIREBASE_SERVICE_ACCOUNT 환경 변수 또는 .env 파일 필수
  static Future<void> initialize() async {
    if (_initialized) {
      print('Firebase already initialized');
      return;
    }

    try {
      // 1. 시스템 환경 변수에서 확인
      _serviceAccountPath = Platform.environment['FIREBASE_SERVICE_ACCOUNT'];

      // 2. 없으면 .env 파일에서 확인
      if (_serviceAccountPath == null) {
        try {
          final env = DotEnv();
          env.load();
          _serviceAccountPath = env['FIREBASE_SERVICE_ACCOUNT'];
        } catch (e) {
          // .env 파일이 없거나 로드 실패
        }
      }

      if (_serviceAccountPath == null) {
        throw Exception('FIREBASE_SERVICE_ACCOUNT not found. '
            'Please set it in .env file or as an environment variable.');
      }

      final serviceAccountFile = File(_serviceAccountPath!);
      if (!serviceAccountFile.existsSync()) {
        throw Exception(
            'Service account file not found at: $_serviceAccountPath');
      }

      print('📄 Service account file found: $_serviceAccountPath');

      // Service Account JSON 파일 읽기
      _serviceAccountJson = jsonDecode(
        await serviceAccountFile.readAsString(),
      );

      _projectId = _serviceAccountJson!['project_id'] as String;
      _databaseUrl = 'https://$_projectId-default-rtdb.firebaseio.com';

      // Service Account 파일에서 직접 Credential 생성
      final credential = ServiceAccountCredential(_serviceAccountPath!);

      _app = FirebaseAdmin.instance.initializeApp(
        AppOptions(
          credential: credential,
          projectId: _projectId,
        ),
      );

      _initialized = true;

      print('✅ Firebase Admin SDK initialized successfully');
      print('📦 Project ID: $_projectId');
      print('🔐 Auth: Ready');
      print('💾 Realtime DB URL: $_databaseUrl');
      print('⚠️  Note: firebase_admin 0.3.1 supports Auth and Realtime DB');
      print('💡 Firestore will use REST API or alternative package');
    } catch (e) {
      print('❌ Firebase initialization failed: $e');
      rethrow;
    }
  }

  /// 초기화 상태 확인
  static bool get isInitialized => _initialized;

  /// Service Account 파일 경로 반환
  static String get serviceAccountPath {
    if (_serviceAccountPath == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }
    return _serviceAccountPath!;
  }

  /// REST API용 Access Token 발급
  static Future<String> getAccessToken() async {
    if (!_initialized || _serviceAccountJson == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }

    final accountCredentials =
        ServiceAccountCredentials.fromJson(_serviceAccountJson!);

    final scopes = [
      'https://www.googleapis.com/auth/userinfo.email',
      'https://www.googleapis.com/auth/firebase.database',
    ];

    final client = await clientViaServiceAccount(accountCredentials, scopes);
    final credentials = client.credentials;

    // 클라이언트는 닫아야 함 (일회성 토큰 발급)
    client.close();

    return credentials.accessToken.data;
  }

  /// Auth 인스턴스 반환
  static Auth auth() {
    if (_app == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }
    return _app!.auth();
  }

  /// Realtime Database 인스턴스 반환 (Deprecated: SDK 사용 시)
  static dynamic database() {
    if (_app == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }
    return _app!.database();
  }

  /// Firebase Admin App 인스턴스 반환
  static App get app {
    if (_app == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }
    return _app!;
  }

  /// Realtime Database URL 반환
  static String get databaseUrl {
    if (_databaseUrl == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }
    return _databaseUrl!;
  }

  /// Project ID 반환
  static String get projectId {
    if (_projectId == null) {
      throw Exception('Firebase not initialized. Call initialize() first.');
    }
    return _projectId!;
  }
}
