import 'package:supabase_flutter/supabase_flutter.dart';
import '../../cards/data/card_validation_repository.dart';

/// A server-acknowledged attendance outcome. Preview-only validation is not a write.
class QrAttendanceResult {
  const QrAttendanceResult({
    required this.status,
    required this.recorded,
    required this.created,
    this.studentName,
    this.studentCode,
    this.attendanceId,
    this.studentId,
    this.recordedAt,
    this.method,
  });

  final String status;
  final bool recorded, created;
  final String? studentName, studentCode, attendanceId, studentId,
      recordedAt, method;

  bool get confirmed => recorded &&
      (status == 'RECORDED' || status == 'ALREADY_MARKED');

  factory QrAttendanceResult.fromJson(
    Map<String, dynamic> json, {
    required String instituteId,
    required String classId,
    required String sessionId,
  }) {
    final status = json['status'];
    if (status is! String ||
        json['recorded'] is! bool ||
        json['created'] is! bool) {
      throw const FormatException('Unexpected attendance response');
    }

    if (status == 'RECORDED' || status == 'ALREADY_MARKED') {
      final record = json['attendance'];
      if (json['valid'] != true ||
          json['recorded'] != true ||
          json['created'] != (status == 'RECORDED') ||
          record is! Map) {
        throw const FormatException('Invalid attendance confirmation');
      }
      final row = Map<String, dynamic>.from(record);
      if (row['institute_id'] != instituteId ||
          row['class_id'] != classId ||
          row['session_id'] != sessionId ||
          row['status'] != 'PRESENT' ||
          row['method'] is! String ||
          !const ['QR_SCAN', 'TOKEN_INPUT', 'MANUAL_ROSTER']
              .contains(row['method']) ||
          row['id'] is! String ||
          row['student_id'] is! String ||
          row['recorded_at'] is! String ||
          row['recorded_by_membership_id'] is! String ||
          (status == 'RECORDED' && row['card_id'] is! String) ||
          json['student_code'] is! String ||
          json['student_name'] is! String) {
        throw const FormatException('Attendance did not match selected session');
      }
      if (status == 'RECORDED' && row['method'] != 'QR_SCAN') {
        throw const FormatException('Unexpected QR recording method');
      }
      return QrAttendanceResult(
        status: status,
        recorded: true,
        created: status == 'RECORDED',
        studentName: json['student_name'] as String,
        studentCode: json['student_code'] as String,
        attendanceId: row['id'] as String,
        studentId: row['student_id'] as String,
        recordedAt: row['recorded_at'] as String,
        method: row['method'] as String,
      );
    }

    // No identifying information is allowed in rejected attendance results.
    if (status != 'CHECK_IN_NOT_OPEN' &&
        (status == 'VALID' || !cardValidationStatuses.contains(status))) {
      throw const FormatException('Unexpected attendance rejection');
    }
    if (json['valid'] != false ||
        json['binding'] != false ||
        json['recorded'] != false ||
        json['created'] != false ||
        json['attendance'] != null ||
        json.keys.toSet().difference({
          'status','valid','binding','recorded','created','attendance',
        }).isNotEmpty) {
      throw const FormatException('Unsafe attendance rejection response');
    }
    return QrAttendanceResult(
      status: status, recorded: false, created: false);
  }
}

abstract class QrAttendanceSource {
  Future<QrAttendanceResult> record(
    String instituteId, String classId, String sessionId, String token);
}

class QrAttendanceRepository implements QrAttendanceSource {
  QrAttendanceRepository(this.client);
  final SupabaseClient client;

  @override
  Future<QrAttendanceResult> record(
      String instituteId, String classId, String sessionId, String token) async {
    // Never normalize, log, cache or persist an opaque QR credential.
    if (!isScannableToken(token)) {
      return const QrAttendanceResult(
        status: 'INVALID_TOKEN', recorded: false, created: false);
    }
    final actor = client.auth.currentUser?.id;
    final accessToken = client.auth.currentSession?.accessToken;
    if (actor == null || accessToken == null) {
      throw StateError('Sign-in required');
    }
    final response = await client.rpc('record_card_attendance', params: {
      'target_institute_id': instituteId,
      'target_class_id': classId,
      'target_session_id': sessionId,
      'qr_token': token,
      'recording_method': 'QR_SCAN',
    });
    if (client.auth.currentUser?.id != actor ||
        client.auth.currentSession?.accessToken != accessToken) {
      throw StateError('Account or session changed during check-in');
    }
    if (response is! Map) {
      throw const FormatException('Unexpected attendance response');
    }
    return QrAttendanceResult.fromJson(
      Map<String, dynamic>.from(response),
      instituteId: instituteId, classId: classId, sessionId: sessionId);
  }
}

String qrAttendanceMessage(QrAttendanceResult result) {
  switch (result.status) {
    case 'RECORDED':
      return 'Present recorded successfully.';
    case 'ALREADY_MARKED':
      return 'Already marked. Original attendance record was preserved.';
    case 'CHECK_IN_NOT_OPEN':
      return 'Check-in is not open for this session. No attendance recorded.';
    default:
      return '${cardValidationMessage(result.status)} No attendance recorded.';
  }
}

String qrAttendanceFailure(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') {
      return 'Attendance recording access denied. Refresh permissions.';
    }
    if (error.code == '22023' &&
        (error.details is String &&
            (error.details as String).contains('CHECK_IN_NOT_OPEN'))) {
      return 'Check-in window closed. No attendance was recorded.';
    }
  }
  return 'Attendance outcome unknown. Do not assume Present or immediately '
      'repeat; check the session register before retrying.';
}
