import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/manual_attendance_repository.dart';

Map<String, dynamic> row({String method = 'MANUAL_ROSTER'}) => {
  'id': 'attendance-1', 'institute_id': 'institute',
  'class_id': 'class', 'session_id': 'session',
  'student_id': 'student', 'status': 'PRESENT',
  'method': method,
  'card_id': method == 'MANUAL_ROSTER' ? null : 'card-1',
  'recorded_by_membership_id': 'member-1',
  'recorded_at': '2026-12-20T10:00:00Z',
};
Map<String, dynamic> success(String status, {String method = 'MANUAL_ROSTER'}) => {
  'status': status, 'valid': true, 'recorded': true,
  'created': status == 'RECORDED',
  'attendance': row(method: method),
  'student_code': 'S100', 'student_name': 'Synthetic Student',
};
Map<String, dynamic> rejected(String status) => {
  'status': status, 'valid': false, 'binding': false,
  'recorded': false, 'created': false, 'attendance': null,
};
ManualAttendanceResult parse(Map<String, dynamic> data) =>
    ManualAttendanceResult.fromJson(data,
      instituteId: 'institute', classId: 'class',
      sessionId: 'session', studentId: 'student');

void main() {
  test('only the three audited reason codes are allowed', () {
    expect(manualAttendanceReasons.keys.toSet(), {
      'CARD_NOT_AVAILABLE', 'CARD_UNREADABLE', 'CARD_NOT_ISSUED',
    });
    expect(manualAttendanceReasons.containsKey('FREE_OVERRIDE'), false);
  });

  test('new manual Present has server method and no card', () {
    final result = parse(success('RECORDED'));
    expect(result.confirmed, true);
    expect(result.created, true);
    expect(result.studentCode, 'S100');
    expect(result.method, 'MANUAL_ROSTER');
    expect(manualAttendanceMessage(result), contains('Present recorded'));
    expect(() => parse(success('RECORDED', method: 'QR_SCAN')),
      throwsFormatException);
  });

  test('ALREADY_MARKED retains original QR method and timestamp', () {
    final result = parse(success('ALREADY_MARKED', method: 'QR_SCAN'));
    expect(result.confirmed, true);
    expect(result.created, false);
    expect(result.method, 'QR_SCAN');
    expect(result.recordedAt, '2026-12-20T10:00:00Z');
    expect(manualAttendanceMessage(result), contains('Already marked'));
  });

  test('unpaid and expired windows are nonwriting rejections', () {
    for (final status in [
      'PAYMENT_REQUIRED', 'OUTSIDE_COVERAGE', 'CHECK_IN_NOT_OPEN',
      'STUDENT_NOT_FOUND', 'STUDENT_INACTIVE', 'ENROLMENT_INACTIVE',
      'INVALID_SESSION', 'SESSION_NOT_OPEN', 'CLASS_INACTIVE',
    ]) {
      final result = parse(rejected(status));
      expect(result.confirmed, false);
      expect(result.recorded, false);
      expect(result.studentName, null);
    }
  });

  test('foreign student, session, class and institute cannot confirm', () {
    for (final field in ['student_id', 'session_id',
        'class_id', 'institute_id']) {
      expect(() => parse({...success('RECORDED'),
        'attendance': {...row(), field: 'foreign'}}),
        throwsFormatException);
    }
  });

  test('rejects contradictory and PII leaking responses', () {
    expect(() => parse({...success('RECORDED'), 'recorded': false}),
      throwsFormatException);
    expect(() => parse({...success('ALREADY_MARKED'), 'created': true}),
      throwsFormatException);
    expect(() => parse({...rejected('PAYMENT_REQUIRED'),
      'student_name': 'hidden'}), throwsFormatException);
    expect(() => parse({...rejected('PAYMENT_REQUIRED'),
      'attendance': row()}), throwsFormatException);
    expect(() => parse({...rejected('VALID')}), throwsFormatException);
  });

  test('unresolved transport outcome requires register reconciliation', () {
    final message = manualAttendanceFailure(StateError('offline'));
    expect(message, contains('outcome unknown'));
    expect(message, contains('Refresh the register'));
    expect(message, isNot(contains('successfully')));
  });
}
