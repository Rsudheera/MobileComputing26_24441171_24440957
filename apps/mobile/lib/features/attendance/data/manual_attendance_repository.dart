import 'package:supabase_flutter/supabase_flutter.dart';
import 'qr_attendance_repository.dart';

const manualAttendanceReasons = <String, String>{
  'CARD_NOT_AVAILABLE': 'Card not available',
  'CARD_UNREADABLE': 'Card unreadable',
  'CARD_NOT_ISSUED': 'Card not issued',
};

class ManualAttendanceResult {
  const ManualAttendanceResult({
    required this.status, required this.recorded, required this.created,
    this.studentId, this.studentCode, this.studentName,
    this.attendanceId, this.method, this.recordedAt,
  });

  final String status;
  final bool recorded, created;
  final String? studentId, studentCode, studentName,
      attendanceId, method, recordedAt;

  bool get confirmed => recorded &&
      (status == 'RECORDED' || status == 'ALREADY_MARKED');

  factory ManualAttendanceResult.fromJson(Map<String, dynamic> json, {
    required String instituteId, required String classId,
    required String sessionId, required String studentId,
  }) {
    final status = json['status'];
    if (status is! String ||
        json['recorded'] is! bool ||
        json['created'] is! bool) {
      throw const FormatException('Unexpected manual attendance response');
    }

    if (status == 'RECORDED' || status == 'ALREADY_MARKED') {
      if (json['valid'] != true || json['recorded'] != true ||
          json['created'] != (status == 'RECORDED') ||
          json['attendance'] is! Map ||
          json['student_code'] is! String ||
          json['student_name'] is! String) {
        throw const FormatException('Invalid manual attendance confirmation');
      }
      final row = Map<String, dynamic>.from(json['attendance'] as Map);
      if (row['institute_id'] != instituteId ||
          row['class_id'] != classId ||
          row['session_id'] != sessionId ||
          row['student_id'] != studentId ||
          row['status'] != 'PRESENT' ||
          row['id'] is! String ||
          row['recorded_at'] is! String ||
          row['recorded_by_membership_id'] is! String ||
          !const ['MANUAL_ROSTER', 'QR_SCAN', 'TOKEN_INPUT']
              .contains(row['method'])) {
        throw const FormatException('Manual attendance was not bound to student/session');
      }
      if (status == 'RECORDED' &&
          (row['method'] != 'MANUAL_ROSTER' || row['card_id'] != null)) {
        throw const FormatException('Unexpected manual attendance evidence');
      }
      return ManualAttendanceResult(
        status: status, recorded: true, created: status == 'RECORDED',
        studentId: studentId,
        studentCode: json['student_code'] as String,
        studentName: json['student_name'] as String,
        attendanceId: row['id'] as String,
        recordedAt: row['recorded_at'] as String,
        method: row['method'] as String,
      );
    }

    const rejected = {
      'INVALID_SESSION', 'SESSION_NOT_OPEN', 'CLASS_INACTIVE',
      'STUDENT_NOT_FOUND', 'STUDENT_INACTIVE', 'ENROLMENT_INACTIVE',
      'PAYMENT_REQUIRED', 'OUTSIDE_COVERAGE', 'CHECK_IN_NOT_OPEN',
    };
    if (!rejected.contains(status) || json['valid'] != false ||
        json['binding'] != false || json['recorded'] != false ||
        json['created'] != false || json['attendance'] != null ||
        json.keys.toSet().difference({
          'status', 'valid', 'binding', 'recorded', 'created', 'attendance',
        }).isNotEmpty) {
      throw const FormatException('Invalid manual attendance rejection');
    }
    return ManualAttendanceResult(
      status: status, recorded: false, created: false);
  }
}

abstract class ManualAttendanceSource {
  Future<ManualAttendanceResult> record(String instituteId, String classId,
      String sessionId, String studentId, String reasonCode);
}

class ManualAttendanceRepository implements ManualAttendanceSource {
  ManualAttendanceRepository(this.client);
  final SupabaseClient client;

  @override
  Future<ManualAttendanceResult> record(String instituteId, String classId,
      String sessionId, String studentId, String reasonCode) async {
    if (!manualAttendanceReasons.containsKey(reasonCode)) {
      throw const FormatException('Select a valid manual attendance reason');
    }
    final user = client.auth.currentUser?.id;
    final accessToken = client.auth.currentSession?.accessToken;
    if (user == null || accessToken == null) {
      throw StateError('Sign-in required');
    }
    final response = await client.rpc('record_manual_attendance', params: {
      'target_institute_id': instituteId,
      'target_class_id': classId,
      'target_session_id': sessionId,
      'target_student_id': studentId,
      'reason_code': reasonCode,
    });
    if (client.auth.currentUser?.id != user ||
        client.auth.currentSession?.accessToken != accessToken) {
      throw StateError('Account changed during manual check-in');
    }
    if (response is! Map) {
      throw const FormatException('Unexpected manual check-in response');
    }
    return ManualAttendanceResult.fromJson(Map<String, dynamic>.from(response),
      instituteId: instituteId, classId: classId,
      sessionId: sessionId, studentId: studentId);
  }
}

String manualAttendanceMessage(ManualAttendanceResult result) {
  switch (result.status) {
    case 'RECORDED':
      return 'Present recorded manually. No card was issued or changed.';
    case 'ALREADY_MARKED':
      return 'Already marked. Original attendance method and time preserved.';
    case 'CHECK_IN_NOT_OPEN':
      return 'Check-in is not open. No attendance recorded.';
    case 'PAYMENT_REQUIRED':
      return 'Payment required. No attendance recorded or override applied.';
    case 'OUTSIDE_COVERAGE':
      return 'Session is outside paid coverage. No attendance recorded.';
    case 'STUDENT_NOT_FOUND':
      return 'Student not found in this institute.';
    case 'STUDENT_INACTIVE':
      return 'Student is inactive.';
    case 'ENROLMENT_INACTIVE':
      return 'Student enrolment does not cover this session.';
    case 'CLASS_INACTIVE':
      return 'Class is archived.';
    case 'SESSION_NOT_OPEN':
      return 'Session is cancelled, superseded or finalised.';
    case 'INVALID_SESSION':
      return 'Selected session is invalid. Refresh the register.';
    default:
      return 'Manual attendance was not confirmed.';
  }
}

String manualAttendanceFailure(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') {
      return 'Manual attendance permission denied. Refresh access.';
    }
    if (error.code == '22023' &&
        error.details is String &&
        (error.details as String).contains('CHECK_IN_NOT_OPEN')) {
      return 'Check-in closed while recording. No attendance saved.';
    }
    if (error.code == '22023' &&
        error.details is String &&
        (error.details as String).contains('INVALID_MANUAL_ATTENDANCE_REASON')) {
      return 'Invalid manual attendance reason. Select a reason again.';
    }
  }
  return 'Attendance outcome unknown. Refresh the register before retrying. '
      'Do not assume Present or send a notification.';
}
