import 'package:supabase_flutter/supabase_flutter.dart';

const finalizationRejections = <String>{
  'INVALID_SESSION', 'SESSION_NOT_HELD', 'SESSION_NOT_ENDED',
  'LEGACY_FINALIZATION_UNSUPPORTED', 'ROSTER_REVIEW_REQUIRED',
  'PREVIEW_CHANGED',
};

bool validFinalizationToken(String token) =>
    RegExp(r'^[0-9a-f]{64}$').hasMatch(token);

class FinalizationCounts {
  const FinalizationCounts({
    required this.roster, required this.present,
    required this.notMarked, required this.absent,
  });
  final int roster, present, notMarked, absent;

  factory FinalizationCounts.fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Missing finalization summary');
    }
    final map = Map<String, dynamic>.from(raw);
    int number(String key) {
      final value = map[key];
      if (value is! int || value < 0) {
        throw const FormatException('Invalid finalization counts');
      }
      return value;
    }
    final counts = FinalizationCounts(
      roster: number('roster_count'),
      present: number('present_count'),
      notMarked: number('not_marked_count'),
      absent: number('absent_count'),
    );
    if (counts.roster != counts.present + counts.notMarked + counts.absent) {
      throw const FormatException('Finalization counts are inconsistent');
    }
    return counts;
  }
}

class FinalizationStudent {
  const FinalizationStudent({
    required this.studentId, required this.enrolmentId,
    required this.code, required this.name,
    required this.status, this.attendanceId,
  });
  final String studentId, enrolmentId, code, name, status;
  final String? attendanceId;

  factory FinalizationStudent.fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Invalid finalization roster');
    }
    final item = Map<String, dynamic>.from(raw);
    final status = item['attendance_status'];
    if (item['student_id'] is! String ||
        item['enrolment_id'] is! String ||
        item['student_code'] is! String ||
        item['student_name'] is! String ||
        !const {'PRESENT', 'NOT_MARKED'}.contains(status) ||
        (status == 'PRESENT') != (item['attendance_id'] is String) ||
        (status == 'NOT_MARKED' && item['attendance_id'] != null)) {
      throw const FormatException('Inconsistent finalization roster entry');
    }
    return FinalizationStudent(
      studentId: item['student_id'] as String,
      enrolmentId: item['enrolment_id'] as String,
      code: item['student_code'] as String,
      name: item['student_name'] as String,
      status: status as String,
      attendanceId: item['attendance_id'] as String?,
    );
  }
}

class FinalizationResult {
  const FinalizationResult({
    required this.status, required this.finalized,
    required this.created, this.previewToken, this.roster = const [],
    this.counts, this.sessionDate, this.startsAt, this.endsAt,
    this.finalizationId, this.finalisedAt, this.finalisedBy,
  });
  final String status;
  final bool finalized, created;
  final String? previewToken, sessionDate, startsAt, endsAt;
  final String? finalizationId, finalisedAt, finalisedBy;
  final FinalizationCounts? counts;
  final List<FinalizationStudent> roster;

  bool get ready => status == 'PREVIEW' && !finalized;
  bool get completed => finalized &&
      (status == 'FINALIZED' || status == 'ALREADY_FINALIZED');

  factory FinalizationResult.fromJson(Map<String, dynamic> data, {
    required String instituteId, required String classId,
    required String sessionId,
  }) {
    final status = data['status'];
    if (status is! String || data['finalized'] is! bool ||
        data['created'] is! bool) {
      throw const FormatException('Unexpected finalization response');
    }
    if (status == 'PREVIEW') {
      if (data['binding'] != false || data['finalized'] != false ||
          data['created'] != false ||
          data['institute_id'] != instituteId ||
          data['class_id'] != classId ||
          data['session_id'] != sessionId ||
          data['session_date'] is! String ||
          data['starts_at'] is! String ||
          data['ends_at'] is! String ||
          data['confirmation_token'] is! String ||
          !validFinalizationToken(data['confirmation_token'] as String) ||
          data['roster'] is! List) {
        throw const FormatException('Invalid finalization preview');
      }
      final students = (data['roster'] as List)
          .map(FinalizationStudent.fromJson).toList(growable: false);
      final seen = <String>{};
      for (final student in students) {
        if (!seen.add(student.studentId)) {
          throw const FormatException('Repeated student in finalization roster');
        }
      }
      final counts = FinalizationCounts.fromJson(data['summary']);
      if (counts.roster != students.length ||
          counts.present != students.where((s) => s.status == 'PRESENT').length ||
          counts.notMarked !=
              students.where((s) => s.status == 'NOT_MARKED').length ||
          counts.absent != 0) {
        throw const FormatException('Finalization preview count mismatch');
      }
      return FinalizationResult(
        status: status, finalized: false, created: false,
        previewToken: data['confirmation_token'] as String,
        sessionDate: data['session_date'] as String,
        startsAt: data['starts_at'] as String,
        endsAt: data['ends_at'] as String,
        counts: counts, roster: students,
      );
    }
    if (status == 'FINALIZED' || status == 'ALREADY_FINALIZED') {
      final counts = FinalizationCounts.fromJson(data['summary']);
      if (data['finalized'] != true ||
          data['created'] != (status == 'FINALIZED') ||
          data['institute_id'] != instituteId ||
          data['class_id'] != classId ||
          data['session_id'] != sessionId ||
          data['finalization_id'] is! String ||
          data['finalised_at'] is! String ||
          data['finalised_by_membership_id'] is! String ||
          counts.notMarked != 0) {
        throw const FormatException('Unconfirmed finalization result');
      }
      return FinalizationResult(
        status: status, finalized: true,
        created: status == 'FINALIZED',
        counts: counts,
        finalizationId: data['finalization_id'] as String,
        finalisedAt: data['finalised_at'] as String,
        finalisedBy: data['finalised_by_membership_id'] as String,
      );
    }
    if (!finalizationRejections.contains(status) ||
        data['finalized'] != false || data['created'] != false ||
        data.keys.toSet().difference({
          'status', 'finalized', 'created',
        }).isNotEmpty) {
      throw const FormatException('Unsafe finalization rejection');
    }
    return FinalizationResult(status: status, finalized: false, created: false);
  }
}

abstract class SessionFinalizationSource {
  Future<FinalizationResult> preview(
      String instituteId, String classId, String sessionId);
  Future<FinalizationResult> finalize(
      String instituteId, String classId, String sessionId,
      String previewToken, {required bool heldConfirmed});
}

class SessionFinalizationRepository implements SessionFinalizationSource {
  SessionFinalizationRepository(this.client);
  final SupabaseClient client;

  Future<Map<String, dynamic>> _rpc(String function,
      Map<String, dynamic> params) async {
    final user = client.auth.currentUser?.id;
    final accessToken = client.auth.currentSession?.accessToken;
    if (user == null || accessToken == null) {
      throw StateError('Sign-in required');
    }
    final raw = await client.rpc(function, params: params);
    if (client.auth.currentUser?.id != user ||
        client.auth.currentSession?.accessToken != accessToken) {
      throw StateError('Account changed during finalization');
    }
    if (raw is! Map) {
      throw const FormatException('Unexpected finalization data');
    }
    return Map<String, dynamic>.from(raw);
  }

  @override
  Future<FinalizationResult> preview(
      String instituteId, String classId, String sessionId) async =>
    FinalizationResult.fromJson(await _rpc('preview_session_finalization', {
      'target_institute_id': instituteId,
      'target_class_id': classId,
      'target_session_id': sessionId,
    }), instituteId: instituteId, classId: classId, sessionId: sessionId);

  @override
  Future<FinalizationResult> finalize(
      String instituteId, String classId, String sessionId,
      String previewToken, {required bool heldConfirmed}) async {
    if (!heldConfirmed || !validFinalizationToken(previewToken)) {
      throw const FormatException('Explicit reviewed held-session confirmation required');
    }
    return FinalizationResult.fromJson(await _rpc('finalize_session_attendance', {
      'target_institute_id': instituteId,
      'target_class_id': classId,
      'target_session_id': sessionId,
      'confirmed_preview_token': previewToken,
      'held_session_confirmed': true,
    }), instituteId: instituteId, classId: classId, sessionId: sessionId);
  }
}

String finalizationStatusMessage(String status) {
  switch (status) {
    case 'FINALIZED':
      return 'Session finalized. Reviewed Not marked students were recorded Absent.';
    case 'ALREADY_FINALIZED':
      return 'This session was already finalized. No additional absences were recorded.';
    case 'PREVIEW_CHANGED':
      return 'Roster or session changed. Reload preview and review again; nothing was finalized.';
    case 'SESSION_NOT_ENDED':
      return 'Session has not ended. Finalization is unavailable.';
    case 'SESSION_NOT_HELD':
      return 'Cancelled or rescheduled session cannot be finalized.';
    case 'ROSTER_REVIEW_REQUIRED':
      return 'Historic attendance and enrolment require administrator review before finalization.';
    case 'LEGACY_FINALIZATION_UNSUPPORTED':
      return 'Legacy finalization cannot be repeated using this screen.';
    case 'INVALID_SESSION':
      return 'Session not found for this class. Refresh selection.';
    default:
      return 'Session was not finalized.';
  }
}

String finalizationFailure(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') {
      return 'Attendance permission denied. Refresh your access.';
    }
    if (error.code == '22023' && error.details is String &&
        (error.details as String).contains('FINALIZATION_CONFIRMATION_REQUIRED')) {
      return 'A fresh preview and explicit held-session confirmation are required.';
    }
  }
  return 'Finalization outcome unknown. Refresh the register and preview before any retry.';
}
