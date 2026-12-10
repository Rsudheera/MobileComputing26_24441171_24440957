import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/classes/data/timetable_repository.dart';
void main() {
  test('validates local times and venue', () {
    expect(validateSchedule('09:00','11:00','Hall A'), isNull);
    expect(validateSchedule('09:00:30','09:01','Hall A'), isNull);
    expect(validateSchedule('09:00','09:00:00','Hall A'), isNotNull);
    expect(validateSchedule('23:00','01:00','Hall A'), isNotNull);
    expect(validateSchedule('24:00','25:00','Hall A'), isNotNull);
    expect(validateSchedule('09:00','11:00',' '), isNotNull);
  });
  test('version periods and replacement eligibility', () {
    const old = ScheduleRule(id:'a', weekday:1,start:'09:00',end:'11:00',venue:'Hall A',from:'2026-12-01',to:'2027-01-01');
    const next = ScheduleRule(id:'b', weekday:1,start:'10:00',end:'12:00',venue:'Hall B',from:'2027-01-01');
    expect(old.status('2026-12-31'),'Current');
    expect(old.status('2027-01-01'),'Historical');
    expect(next.status('2026-12-31'),'Upcoming');
    expect(next.status('2027-01-01'),'Current');
    expect(old.canReplace,isFalse);
    expect(next.canReplace,isTrue);
  });
}
