import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/classes/data/timetable_repository.dart';
import 'package:tuition_mobile_app/features/classes/data/session_repository.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_assignment_repository.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_conflict_error.dart';

void main() {
  test('all documented teacher conflict details are displayed across workflows', () {
    const details = ['TEACHER_SESSION_CONFLICT','TEACHER_TIMETABLE_CONFLICT','TEACHER_CALENDAR_CONFLICT'];
    final expected = ['overlapping class session','overlapping weekly timetable','overlapping planned or dated lesson'];
    for (var i = 0; i < details.length; i++) {
      final error = PostgrestException(message: 'conflict', code: '23P01', details: details[i]);
      final parsed = teacherConflictMessage(error);
      expect(parsed, contains(expected[i]));
      expect(parsed, contains('No changes were saved'));
      expect(timetableError(error), parsed);
      expect(sessionError(error), parsed);
      expect(assignmentError(error), parsed);
    }
  });

  test('non-teacher overlap retains existing fallback messages', () {
    final generic = PostgrestException(message: 'overlap', code: '23P01');
    final unknown = PostgrestException(message: 'overlap', code: '23P01', details: 'UNRECOGNIZED');
    expect(teacherConflictMessage(generic), isNull);
    expect(teacherConflictMessage(unknown), isNull);
    expect(timetableError(generic), contains('class or venue'));
    expect(sessionError(generic), contains('Session conflict'));
    expect(assignmentError(generic), contains('Assignment overlaps'));
    expect(teacherConflictMessage(PostgrestException(message: 'invalid',code:'22023',details:'TEACHER_SESSION_CONFLICT')), isNull);
  });

  test('authorization and validation errors retain existing mappings', () {
    expect(timetableError(PostgrestException(message:'denied',code:'42501')), contains('permission'));
    expect(sessionError(PostgrestException(message:'denied',code:'42501')), contains('Permission denied'));
    expect(assignmentError(PostgrestException(message:'denied',code:'42501')), contains('owner'));
    expect(timetableError(PostgrestException(message:'invalid',code:'22023')), contains('Schedule rejected'));
    expect(sessionError(PostgrestException(message:'invalid',code:'22023')), contains('Session rejected'));
  });
}
