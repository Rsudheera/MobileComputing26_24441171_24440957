import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_finalization_repository.dart';

final token = 'a' * 64;

Map<String, dynamic> item(String status, String id) => {
  'student_id': id, 'enrolment_id': 'enrol-$id',
  'student_code': 'ST$id', 'student_name': 'Synthetic $id',
  'attendance_id': status == 'PRESENT' ? 'att-$id' : null,
  'attendance_status': status,
};

Map<String, dynamic> preview() => {
  'status': 'PREVIEW', 'binding': false, 'finalized': false, 'created': false,
  'institute_id': 'i', 'class_id': 'c', 'session_id': 's',
  'session_date': '2026-12-20',
  'starts_at': '2026-12-20T08:00:00Z',
  'ends_at': '2026-12-20T10:00:00Z',
  'confirmation_token': token,
  'roster': [item('PRESENT', '1'), item('NOT_MARKED', '2')],
  'summary': {
    'roster_count': 2, 'present_count': 1,
    'not_marked_count': 1, 'absent_count': 0,
  },
};

Map<String, dynamic> complete(String status) => {
  'status': status, 'finalized': true, 'created': status == 'FINALIZED',
  'institute_id': 'i', 'class_id': 'c', 'session_id': 's',
  'finalization_id': 'final-1',
  'finalised_at': '2026-12-20T11:00:00Z',
  'finalised_by_membership_id': 'staff-1',
  'summary': {
    'roster_count': 2, 'present_count': 1,
    'not_marked_count': 0, 'absent_count': 1,
  },
};
FinalizationResult parse(Map<String, dynamic> data) =>
  FinalizationResult.fromJson(data,
    instituteId: 'i', classId: 'c', sessionId: 's');

void main() {
  test('exact lowercase 64 hex preview fingerprint', () {
    expect(validFinalizationToken(token), true);
    expect(validFinalizationToken('A' * 64), false);
    expect(validFinalizationToken('a' * 63), false);
    expect(validFinalizationToken(' $token'), false);
  });

  test('preview is nonbinding with complete proposed absence roster', () {
    final result = parse(preview());
    expect(result.ready, true);
    expect(result.completed, false);
    expect(result.roster.length, 2);
    expect(result.counts!.present, 1);
    expect(result.counts!.notMarked, 1);
    expect(result.previewToken, token);
  });

  test('finalized and replay distinguish created state and original totals', () {
    final committed = parse(complete('FINALIZED'));
    final replay = parse(complete('ALREADY_FINALIZED'));
    expect(committed.completed, true);
    expect(committed.created, true);
    expect(replay.completed, true);
    expect(replay.created, false);
    expect(replay.counts!.absent, 1);
  });

  test('cross-tenant and wrong-session preview and success are rejected', () {
    for (final field in ['institute_id', 'class_id', 'session_id']) {
      expect(() => parse({...preview(), field: 'other'}), throwsFormatException);
      expect(() => parse({...complete('FINALIZED'), field: 'other'}),
        throwsFormatException);
    }
  });

  test('changed roster and invalid fingerprint require new review', () {
    expect(() => parse({...preview(), 'confirmation_token': 'invalid'}),
      throwsFormatException);
    expect(() => parse({...preview(), 'roster': [
      item('PRESENT', '1'), item('PRESENT', '1')]}),
      throwsFormatException);
    expect(() => parse({...preview(), 'summary': {
      ...(preview()['summary'] as Map<String, dynamic>),
      'present_count': 2, 'not_marked_count': 0,
    }}), throwsFormatException);
    final result = parse({
      'status': 'PREVIEW_CHANGED', 'finalized': false, 'created': false,
    });
    expect(result.ready, false);
    expect(result.completed, false);
  });

  test('rejects contradictory success and unexpected PII in rejections', () {
    expect(() => parse({...complete('FINALIZED'), 'created': false}),
      throwsFormatException);
    expect(() => parse({...complete('ALREADY_FINALIZED'), 'created': true}),
      throwsFormatException);
    expect(() => parse({
      'status': 'SESSION_NOT_ENDED', 'finalized': false, 'created': false,
      'student_name': 'private',
    }), throwsFormatException);
  });

  test('network uncertainty never claims session finalized', () {
    expect(finalizationFailure(StateError('offline')),
      contains('outcome unknown'));
    expect(finalizationStatusMessage('PREVIEW_CHANGED'),
      contains('Reload preview'));
  });
}
