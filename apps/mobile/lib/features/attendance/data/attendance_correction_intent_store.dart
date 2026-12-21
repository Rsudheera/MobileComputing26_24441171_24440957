import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'attendance_correction_repository.dart';

/// Device-local encrypted intent for an ambiguous correction write.
/// The identical UUID/payload must survive transport failure and app restart.
abstract class AttendanceCorrectionIntentStore {
  Future<CorrectionIntent?> read(String accountId, String instituteId,
      String classId, String sessionId, String attendanceId);
  Future<void> write(CorrectionIntent intent);
  Future<void> clear(String accountId, String instituteId,
      String classId, String sessionId, String attendanceId);
}

class SecureAttendanceCorrectionIntentStore
    implements AttendanceCorrectionIntentStore {
  SecureAttendanceCorrectionIntentStore({FlutterSecureStorage? storage})
      : storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage storage;

  String _key(String account, String institute, String classId,
      String sessionId, String attendance) =>
    'attendance_correction_v1_${account}_${institute}_${classId}_'
    '${sessionId}_${attendance}';

  @override
  Future<CorrectionIntent?> read(String accountId, String instituteId,
      String classId, String sessionId, String attendanceId) async {
    final data = await storage.read(
      key: _key(accountId, instituteId, classId, sessionId, attendanceId));
    if (data == null) return null;
    final intent = CorrectionIntent.fromJson(
      Map<String, dynamic>.from(jsonDecode(data) as Map));
    if (intent.accountId != accountId ||
        intent.instituteId != instituteId ||
        intent.classId != classId || intent.sessionId != sessionId ||
        intent.attendanceId != attendanceId) {
      throw StateError('Stored correction intent scope mismatch');
    }
    return intent;
  }

  @override
  Future<void> write(CorrectionIntent intent) => storage.write(
    key: _key(intent.accountId, intent.instituteId, intent.classId,
      intent.sessionId, intent.attendanceId),
    value: jsonEncode(intent.toJson()));

  @override
  Future<void> clear(String accountId, String instituteId,
      String classId, String sessionId, String attendanceId) => storage.delete(
    key: _key(accountId, instituteId, classId, sessionId, attendanceId));
}
