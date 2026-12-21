import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_repository.dart';

Map<String, dynamic> event(int version, {String to = 'ABSENT'}) => {
  'id': 'correction-$version', 'institute_id': 'i',
  'attendance_id': 'att', 'finalization_id': 'closure',
  'version': version,
  'from_status': to == 'ABSENT' ? 'PRESENT' : 'ABSENT',
  'to_status': to,
  'reason': 'Wrong recorded status',
  'corrected_by_membership_id': 'staff',
  'corrected_at': '2026-12-21T12:00:00Z',
  'paid_obligation_id': to == 'PRESENT' ? 'obligation' : null,
};
AttendanceCorrectionOutcome parse(Map<String, dynamic> data,
    {int expected = 0, String to = 'ABSENT'}) =>
  AttendanceCorrectionOutcome.fromJson(data,
    instituteId: 'i', attendanceId: 'att',
    expectedVersion: expected, toStatus: to);

void main() {
  test('normalized correction reasons are bounded and control-free', () {
    expect(validCorrectionReason('Wrong status'), true);
    expect(validCorrectionReason('no'), false);
    expect(validCorrectionReason('a' * 241), false);
    expect(validCorrectionReason('bad\nreason'), false);
  });

  test('CORRECTED confirms versioned append-only event', () {
    final result = parse({
      'status': 'CORRECTED', 'created': true,
      'correction': event(1),
    });
    expect(result.acknowledged, true);
    expect(result.created, true);
    expect(result.correction!.version, 1);
    expect(result.correction!.reason, 'Wrong recorded status');
  });

  test('EXISTING is replay of immutable prior event, not a new write', () {
    final result = parse({
      'status': 'EXISTING', 'created': false,
      'correction': event(2, to: 'PRESENT'),
    }, expected: 1, to: 'PRESENT');
    expect(result.created, false);
    expect(result.acknowledged, true);
    expect(result.correction!.fromStatus, 'ABSENT');
  });

  test('wrong status, version, tenant or attendance cannot acknowledge', () {
    for (final row in [
      {...event(1), 'institute_id': 'foreign'},
      {...event(1), 'attendance_id': 'foreign'},
      event(2),
      {...event(1), 'to_status': 'PRESENT'},
      {...event(1), 'request_id': 'leaked-id'},
    ]) {
      expect(() => parse({
        'status': 'CORRECTED', 'created': true,
        'correction': row,
      }), throwsFormatException);
    }
  });

  test('version changed and no change do not confirm a correction', () {
    final changed = parse({
      'status': 'VERSION_CHANGED', 'created': false,
      'current_version': 3, 'current_status': 'PRESENT',
    });
    expect(changed.acknowledged, false);
    expect(changed.currentVersion, 3);
    expect(correctionOutcomeMessage(changed), contains('Refresh'));
    expect(parse({
      'status': 'NO_CHANGE', 'created': false,
      'current_version': 0, 'current_status': 'PRESENT',
    }).created, false);
  });

  test('negative statuses cannot leak correction details', () {
    expect(parse({
      'status': 'PAYMENT_REQUIRED', 'created': false,
    }).acknowledged, false);
    expect(() => parse({
      'status': 'PAYMENT_REQUIRED', 'created': false,
      'student_name': 'private',
    }), throwsFormatException);
  });

  test('descending version history pages require correct cursor', () {
    final history = AttendanceCorrectionHistory.fromJson({
      'attendance_id': 'att', 'items': [event(3), event(2, to: 'PRESENT')],
      'has_more': true, 'next_before_version': 2,
    }, instituteId: 'i', attendanceId: 'att');
    expect(history.items.length, 2);
    expect(history.nextBeforeVersion, 2);
    expect(() => AttendanceCorrectionHistory.fromJson({
      'attendance_id': 'att', 'items': [event(2), event(3)],
      'has_more': false, 'next_before_version': null,
    }, instituteId: 'i', attendanceId: 'att'), throwsFormatException);
    expect(() => AttendanceCorrectionHistory.fromJson({
      'attendance_id': 'att', 'items': [event(3)],
      'has_more': true, 'next_before_version': 5,
    }, instituteId: 'i', attendanceId: 'att'), throwsFormatException);
  });

  test('serialized intent retains exact key, version, reason and scope', () {
    const intent = CorrectionIntent(
      requestId: 'd101d2e4-38c0-46b3-85d6-b593e8cadf21',
      accountId: 'user', instituteId: 'i', classId: 'c',
      sessionId: 's', attendanceId: 'att', expectedVersion: 1,
      correctedStatus: 'PRESENT', reason: 'Student was present',
    );
    final reconstructed = CorrectionIntent.fromJson(intent.toJson());
    expect(reconstructed.requestId, intent.requestId);
    expect(reconstructed.expectedVersion, 1);
    expect(reconstructed.reason, 'Student was present');
    expect(reconstructed.toJson(), intent.toJson());
  });

  test('uncertain transport does not claim correction was saved', () {
    expect(correctionErrorMessage(StateError('offline')),
      contains('outcome unknown'));
  });
}
