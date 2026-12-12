import 'package:supabase_flutter/supabase_flutter.dart';

/// The backend is authoritative; this only interprets documented PostgREST
/// conflict details. Never infer a teacher identity or an override capability.
String? teacherConflictMessage(Object error) {
  if (error is! PostgrestException || error.code != '23P01') return null;
  switch (error.details) {
    case 'TEACHER_SESSION_CONFLICT':
      return 'Teacher scheduling conflict: an assigned teacher has an overlapping class session. No changes were saved. Review the teacher assignments and session times.';
    case 'TEACHER_TIMETABLE_CONFLICT':
      return 'Teacher scheduling conflict: an assigned teacher has an overlapping weekly timetable. No changes were saved. Review the teacher assignments and timetable.';
    case 'TEACHER_CALENDAR_CONFLICT':
      return 'Teacher scheduling conflict: an assigned teacher has an overlapping planned or dated lesson. No changes were saved. Review the teacher assignments, timetable and sessions.';
    default:
      return null;
  }
}
