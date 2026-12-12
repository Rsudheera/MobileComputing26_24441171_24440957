import 'package:supabase_flutter/supabase_flutter.dart';

class TeacherAssignment {
  const TeacherAssignment(this.id, this.classId, this.from, this.to, {this.teacherId = ''});
  final String teacherId;
  final String id, classId, from;
  final String? to;
  factory TeacherAssignment.fromJson(Map<String, dynamic> row) => TeacherAssignment(
    row['id'] as String, row['class_id'] as String,
    row['effective_from'] as String, row['effective_to'] as String?, teacherId: row['teacher_id'] as String);

  String status(String today) {
    if (to == from) return 'Cancelled / zero-day';
    if (to != null && to!.compareTo(today) <= 0) return 'Historical';
    if (from.compareTo(today) > 0) return 'Upcoming';
    return 'Current';
  }

  bool canEnd(String today) => status(today) == 'Current' || status(today) == 'Upcoming';
}

bool validAssignmentDates(String from, String? to, String today) =>
  from.compareTo(today) >= 0 && (to == null || to.compareTo(from) > 0);

abstract class TeacherAssignmentSource {
  Future<List<TeacherAssignment>> load(String instituteId, String teacherId);
  Future<void> assign(String instituteId, String teacherId, String classId, String from, String? to);
  Future<void> end(String instituteId, String assignmentId, String to);
}

abstract class ClassAssignmentSource implements TeacherAssignmentSource {
  Future<List<TeacherAssignment>> loadForClass(String instituteId, String classId);
}

class TeacherAssignmentRepository implements ClassAssignmentSource {
  TeacherAssignmentRepository(this.client);
  final SupabaseClient client;
  String _user() => client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  void _verify(String user) {
    if (_user() != user) {
      throw StateError('Session changed');
    }
  }

  @override
  Future<List<TeacherAssignment>> load(String instituteId, String teacherId) =>
    _load(instituteId, 'teacher_id', teacherId);

  @override
  Future<List<TeacherAssignment>> loadForClass(String instituteId, String classId) =>
    _load(instituteId, 'class_id', classId);

  Future<List<TeacherAssignment>> _load(String instituteId, String column, String id) async {
    final user = _user();
    final result = <TeacherAssignment>[];
    String? cursor;
    while (true) {
      _verify(user);
      var query = client.from('class_teacher_assignments')
        .select('id,class_id,teacher_id,effective_from,effective_to')
        .eq('institute_id', instituteId).eq(column, id);
      if (cursor != null) {
        query = query.gt('id', cursor);
      }
      final rows = await query.order('id').limit(200);
      _verify(user);
      result.addAll(rows.map(TeacherAssignment.fromJson));
      if (rows.length < 200) break;
      cursor = rows.last['id'] as String;
    }
    result.sort((a,b) => b.from.compareTo(a.from));
    return result;
  }

  Future<void> _write(String instituteId, String operation, Map<String,dynamic> payload) async {
    final user = _user();
    final result = await client.rpc('teacher_assignment_operation', params: {
      'target_institute_id': instituteId, 'operation': operation, 'payload': payload,
    });
    _verify(user);
    if (result is! Map || result['id'] is! String || result['operation'] != operation) {
      throw StateError('Unexpected assignment response');
    }
  }

  @override
  Future<void> assign(String instituteId, String teacherId, String classId, String from, String? to) =>
    _write(instituteId, 'ASSIGN_TEACHER', {'teacher_id': teacherId, 'class_id': classId,
      'effective_from': from, 'effective_to': to});

  @override
  Future<void> end(String instituteId, String assignmentId, String to) =>
    _write(instituteId, 'REMOVE_TEACHER_ASSIGNMENT', {'assignment_id': assignmentId, 'effective_to': to});
}

String assignmentError(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') return 'Only an active owner administrator can manage assignments.';
    if (error.code == '23P01') {
      switch (error.details) {
        case 'TEACHER_SESSION_CONFLICT': return 'Teacher has an overlapping session.';
        case 'TEACHER_TIMETABLE_CONFLICT': return 'Teacher has an overlapping weekly timetable.';
        case 'TEACHER_CALENDAR_CONFLICT': return 'Teacher has an overlapping planned or dated lesson.';
        default: return 'Assignment overlaps an existing assignment or schedule.';
      }
    }
    if (error.code == '22023') return 'Assignment or dates are no longer valid. Check active records and dates.';
  }
  return 'Operation could not be confirmed. Refresh assignments before retrying.';
}
