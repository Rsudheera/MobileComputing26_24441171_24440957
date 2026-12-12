import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_assignment_repository.dart';

void main() {
  test('half-open periods and zero-day cancellations', () {
    const current = TeacherAssignment('1', 'c', '2027-01-01', '2027-02-01');
    expect(current.status('2027-01-01'), 'Current');
    expect(current.status('2027-02-01'), 'Historical');
    expect(current.status('2026-12-31'), 'Upcoming');
    expect(current.canEnd('2027-02-01'), isFalse);
    const cancelled = TeacherAssignment('2', 'c', '2027-01-01', '2027-01-01');
    expect(cancelled.status('2026-12-31'), 'Cancelled / zero-day');
    expect(cancelled.canEnd('2026-12-31'), isFalse);
  });
  test('new assignment dates', () {
    expect(validAssignmentDates('2027-01-01', null, '2027-01-01'), isTrue);
    expect(validAssignmentDates('2027-01-01', '2027-01-02', '2027-01-01'), isTrue);
    expect(validAssignmentDates('2027-01-01', '2027-01-01', '2027-01-01'), isFalse);
    expect(validAssignmentDates('2026-12-31', null, '2027-01-01'), isFalse);
  });
}
