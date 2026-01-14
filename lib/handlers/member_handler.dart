import 'dart:convert';
import 'package:shelf/shelf.dart';
import '../services/firestore_service.dart';

class MemberHandler {
  final FirestoreService _firestoreService;

  MemberHandler(this._firestoreService);

  // GET /members/<uid>
  Future<Response> getMember(Request request, String uid) async {
    try {
      final user = await _firestoreService.getUser(uid);
      if (user == null) {
        return Response.notFound(jsonEncode({'error': 'User not found'}));
      }
      return Response.ok(
        jsonEncode(user.toFirestore()),
        headers: {'Content-Type': 'application/json'},
      );
    } catch (e) {
      print('Error in getMember: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }

  // POST /members/<uid>/manner
  // Body: { "delta": int }
  Future<Response> updateMannerPoint(Request request, String uid) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;
      final delta = data['delta'] as int?;

      if (delta == null) {
        return Response.badRequest(
            body: jsonEncode({'error': 'delta is required'}));
      }

      await _firestoreService.updateMannerPoint(uid, delta);
      return Response.ok(jsonEncode({'success': true}));
    } catch (e) {
      print('Error in updateMannerPoint: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }

  // POST /members/<uid>/report
  // Body: { "type": "report" | "praise" }
  Future<Response> reportMember(Request request, String uid) async {
    try {
      final body = await request.readAsString();
      final data = jsonDecode(body) as Map<String, dynamic>;
      final type = data['type'] as String?;

      if (type != 'report' && type != 'praise') {
        return Response.badRequest(
            body: jsonEncode({'error': 'Invalid report type'}));
      }

      await _firestoreService.updateReportHistory(uid, type == 'report');

      // 신고 시 매너 점수도 자동 차감 로직이 필요하면 여기서 호출
      if (type == 'report') {
        await _firestoreService.updateMannerPoint(uid, -1);
      } else {
        await _firestoreService.updateMannerPoint(uid, 1);
      }

      return Response.ok(jsonEncode({'success': true}));
    } catch (e) {
      print('Error in reportMember: $e');
      return Response.internalServerError(
          body: jsonEncode({'error': 'Internal server error'}));
    }
  }
}
