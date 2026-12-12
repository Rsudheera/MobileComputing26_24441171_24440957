import '../../teachers/data/teacher_conflict_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ClassSession {
  ClassSession(Map<String,dynamic> row)
    : id = row['id'] as String, status = row['status'] as String,
      venue = row['venue_name'] as String,
      start = DateTime.parse(row['starts_at'] as String),
      end = DateTime.parse(row['ends_at'] as String),
      previousId = row['rescheduled_from_session_id'] as String?,
      finalised = row['finalised_at'] != null;
  final String id, status, venue;
  final DateTime start, end;
  final String? previousId;
  final bool finalised;
  bool editable(DateTime now) => status == 'SCHEDULED' && !finalised && start.isAfter(now);
}
bool validGenerationRange(DateTime from, DateTime to, DateTime today) {
  DateTime day(DateTime d) => DateTime.utc(d.year,d.month,d.day);
  final days = day(to).difference(day(from)).inDays;
  return !day(from).isBefore(day(today)) && days >= 1 && days <= 90;
}
class SessionRepository {
  SessionRepository(this.client);
  final SupabaseClient client;
  String _user() => client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  Future<List<ClassSession>> load(String institute, String classId) async {
    final user = _user();
    final result = <ClassSession>[];
    String? cursor;
    while (true) {
      var q = client.from('sessions').select('id,status,venue_name,starts_at,ends_at,rescheduled_from_session_id,finalised_at')
        .eq('institute_id',institute).eq('class_id',classId);
      if (cursor != null) {
        q = q.gt('id',cursor);
      }
      final rows = await q.order('id').limit(200);
      if (_user() != user) {
        throw StateError('Session changed');
      }
      result.addAll(rows.map(ClassSession.new));
      if (rows.length < 200) {
        break;
      }
      cursor = rows.last['id'] as String;
    }
    result.sort((a,b) => a.start.compareTo(b.start));
    return result;
  }
  Future<List<Map<String,dynamic>>> history(String institute, String sessionId) async {
    final user = _user();
    final rows = await client.from('session_change_history')
      .select('change_type,reason,changed_at,old_starts_at,old_ends_at,new_starts_at,new_ends_at')
      .eq('institute_id',institute).eq('session_id',sessionId).order('changed_at');
    if (_user() != user) {
      throw StateError('Session changed');
    }
    return rows;
  }
  Future<String> write(String institute,String classId,String operation,Map<String,dynamic> payload) async {
    final user = _user();
    final result = await client.rpc('class_operation',params:{
      'target_institute_id':institute,'operation':operation,
      'payload':{...payload,'class_id':classId},
    });
    if (_user() != user || result is! Map || result['operation'] != operation || result['id'] is! String) {
      throw StateError('Change not confirmed');
    }
    if (operation == 'GENERATE_SESSIONS') {
      return 'Created: ${result['created_count']} · Existing: ${result['skipped_existing_count']} · Elapsed: ${result['skipped_past_count']}';
    }
    return 'Session change saved.';
  }
}
String sessionError(Object error) {
  final teacherMessage = teacherConflictMessage(error);
  if (teacherMessage != null) return teacherMessage;
  if (error is PostgrestException) {
    if (error.code == '23P01') {
      return 'Session conflict. No changes were saved.';
    }
    if (error.code == '42501') {
      return 'Permission denied.';
    }
    if (error.code == '22023' || error.code == '23505') {
      return 'Session rejected. Check dates, status and generation limits.';
    }
  }
  return 'Change not confirmed. Refresh and check sessions before retrying.';
}
