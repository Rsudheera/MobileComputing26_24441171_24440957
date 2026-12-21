import 'package:supabase_flutter/supabase_flutter.dart';

const attendanceStatuses = {'PRESENT', 'ABSENT', 'NOT_MARKED'};
const registerPaymentStatuses = {'PAID', 'UNPAID', 'ZERO_FEE', 'NOT_GENERATED'};

class RegisterStudent {
  const RegisterStudent({
    required this.id, required this.code, required this.name,
    required this.status, required this.paymentStatus,
    required this.active, required this.dateEligible,
    required this.coverageIncludesDate, this.method, this.recordedAt,
    this.attendanceId, this.correctionVersion = 0,
    this.originalStatus,
  });
  final String id, code, name, status, paymentStatus;
  final bool active, dateEligible, coverageIncludesDate;
  final String? method, recordedAt, attendanceId;
  final int correctionVersion;
  final String? originalStatus;

  factory RegisterStudent.fromJson(Map<String, dynamic> data) {
    final status = data['attendance_status'];
    final payment = data['payment_status'];
    if (data['student_id'] is! String ||
        data['student_code'] is! String ||
        data['student_name'] is! String ||
        data['student_active'] is! bool ||
        data['date_eligible'] is! bool ||
        data['coverage_snapshot_includes_date'] is! bool ||
        !attendanceStatuses.contains(status) ||
        !registerPaymentStatuses.contains(payment) ||
        (data['attendance_id'] != null && data['attendance_id'] is! String) ||
        (data['method'] != null && data['method'] is! String) ||
        (data['recorded_at'] != null && data['recorded_at'] is! String) ||
        (data['original_attendance_status'] != null &&
            !attendanceStatuses.contains(data['original_attendance_status'])) ||
        (data['correction_version'] != null &&
            (data['correction_version'] is! int ||
             (data['correction_version'] as int) < 0))) {
      throw const FormatException('Unexpected attendance student data');
    }
    final attendanceId = data['attendance_id'] as String?;
    if ((status == 'NOT_MARKED') != (attendanceId == null)) {
      throw const FormatException('Inconsistent attendance evidence');
    }
    return RegisterStudent(
      id: data['student_id'] as String,
      code: data['student_code'] as String,
      name: data['student_name'] as String,
      active: data['student_active'] as bool,
      dateEligible: data['date_eligible'] as bool,
      coverageIncludesDate: data['coverage_snapshot_includes_date'] as bool,
      status: status as String,
      paymentStatus: payment as String,
      attendanceId: attendanceId,
      method: data['method'] as String?,
      recordedAt: data['recorded_at'] as String?,
      correctionVersion: data['correction_version'] as int? ?? 0,
      originalStatus: data['original_attendance_status'] as String?,
    );
  }
}

class RegisterCursor {
  const RegisterCursor(this.code, this.studentId);
  final String code, studentId;

  factory RegisterCursor.fromJson(Map<String, dynamic> data) {
    final code = data['after_student_code'];
    final student = data['after_student_id'];
    if (code is! String || code.isEmpty || student is! String ||
        student.isEmpty) {
      throw const FormatException('Invalid register cursor');
    }
    return RegisterCursor(code, student);
  }
}

class RegisterSummary {
  const RegisterSummary(this.roster, this.dateEligible, this.present,
      this.notMarked, this.absent);
  final int roster, dateEligible, present, notMarked, absent;
  factory RegisterSummary.fromJson(Map<String, dynamic> data) {
    int count(String key) {
      final value = data[key];
      if (value is! int || value < 0) {
        throw const FormatException('Invalid register summary');
      }
      return value;
    }
    return RegisterSummary(
      count('roster_count'), count('date_eligible_count'),
      count('present_count'), count('not_marked_count'), count('absent_count'));
  }
}

class SessionAttendancePage {
  const SessionAttendancePage({
    required this.available, required this.windowOpen,
    required this.sessionStatus, required this.sessionDate,
    required this.finalised, required this.summary,
    required this.matchedCount, required this.students,
    required this.hasMore, this.cursor,
  });
  final bool available, windowOpen, finalised, hasMore;
  final String sessionStatus, sessionDate;
  final RegisterSummary summary;
  final int matchedCount;
  final List<RegisterStudent> students;
  final RegisterCursor? cursor;

  factory SessionAttendancePage.fromJson(Map<String, dynamic> data, {
    required String instituteId, required String classId,
    required String sessionId,
  }) {
    if (data['institute_id'] != instituteId ||
        data['class_id'] != classId ||
        data['session_id'] != sessionId ||
        data['register_available'] is! bool ||
        data['new_check_in_window_open'] is! bool ||
        data['session_status'] is! String ||
        data['session_date'] is! String ||
        data['has_more'] is! bool ||
        data['matched_count'] is! int ||
        (data['matched_count'] as int) < 0 ||
        data['summary'] is! Map ||
        data['items'] is! List) {
      throw const FormatException('Register does not match selected session');
    }
    final more = data['has_more'] as bool;
    final rawCursor = data['next_cursor'];
    if (more != (rawCursor != null) ||
        (rawCursor != null && rawCursor is! Map)) {
      throw const FormatException('Invalid register pagination');
    }
    final items = (data['items'] as List).map((item) {
      if (item is! Map) {
        throw const FormatException('Invalid roster entry');
      }
      return RegisterStudent.fromJson(Map<String, dynamic>.from(item));
    }).toList(growable: false);
    final available = data['register_available'] as bool;
    if (!available && (items.isNotEmpty || more)) {
      throw const FormatException('Unavailable session has a roster');
    }
    return SessionAttendancePage(
      available: available,
      windowOpen: data['new_check_in_window_open'] as bool,
      finalised: data['finalised_at'] != null,
      sessionStatus: data['session_status'] as String,
      sessionDate: data['session_date'] as String,
      summary: RegisterSummary.fromJson(
        Map<String, dynamic>.from(data['summary'] as Map)),
      matchedCount: data['matched_count'] as int,
      students: items,
      hasMore: more,
      cursor: rawCursor is Map
          ? RegisterCursor.fromJson(Map<String, dynamic>.from(rawCursor))
          : null,
    );
  }
}

abstract class SessionAttendanceRegisterSource {
  Future<SessionAttendancePage> load(
    String instituteId, String classId, String sessionId, {
    String? search, RegisterCursor? cursor, int pageSize = 50,
  });
}

class SessionAttendanceRegisterRepository
    implements SessionAttendanceRegisterSource {
  SessionAttendanceRegisterRepository(this.client);
  final SupabaseClient client;

  @override
  Future<SessionAttendancePage> load(
      String instituteId, String classId, String sessionId, {
      String? search, RegisterCursor? cursor, int pageSize = 50}) async {
    if (pageSize < 1 || pageSize > 100 ||
        (search != null &&
         (search.length > 120 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(search)))) {
      throw const FormatException('Invalid register search');
    }
    final userId = client.auth.currentUser?.id;
    final token = client.auth.currentSession?.accessToken;
    if (userId == null || token == null) {
      throw StateError('Sign-in required');
    }
    final response = await client.rpc('get_session_attendance_register',
      params: {
        'target_institute_id': instituteId,
        'target_class_id': classId,
        'target_session_id': sessionId,
        'search_text': search?.trim().isEmpty == true ? null : search?.trim(),
        'after_student_code': cursor?.code,
        'after_student_id': cursor?.studentId,
        'page_size': pageSize,
      });
    if (client.auth.currentUser?.id != userId ||
        client.auth.currentSession?.accessToken != token) {
      throw StateError('Account changed during register read');
    }
    if (response is! Map) {
      throw const FormatException('Invalid attendance register response');
    }
    return SessionAttendancePage.fromJson(
      Map<String, dynamic>.from(response),
      instituteId: instituteId, classId: classId, sessionId: sessionId);
  }
}

String attendanceRegisterFailure(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') {
      return 'Attendance register access denied. Refresh permissions.';
    }
    if (error.code == '22023') {
      return 'Session or search is invalid. Refresh and select a session again.';
    }
  }
  return 'Unable to load the attendance register. Check connection and retry.';
}
