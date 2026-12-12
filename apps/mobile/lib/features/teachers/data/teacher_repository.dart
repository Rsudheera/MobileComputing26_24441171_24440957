import 'package:supabase_flutter/supabase_flutter.dart';

class TeacherDetails {
  const TeacherDetails({required this.code, required this.name,
    this.phone = '', this.email = '', this.subjects = const []});
  final String code, name, phone, email;
  final List<String> subjects;

  Map<String, dynamic> toJson() => {
    'teacher_code': code.trim().toUpperCase(),
    'full_name': name.trim(),
    'phone': phone.trim().isEmpty ? null : phone.trim(),
    'email': email.trim().isEmpty ? null : email.trim(),
    'subjects': subjects.map((s) => s.trim()).toList(),
  };
}

class TeacherRecord {
  const TeacherRecord(this.id, this.details, this.active);
  final String id;
  final TeacherDetails details;
  final bool active;
  factory TeacherRecord.fromJson(Map<String, dynamic> row) => TeacherRecord(
    row['id'] as String,
    TeacherDetails(code: row['teacher_code'] as String,
      name: row['full_name'] as String,
      phone: row['phone_e164'] as String? ?? '',
      email: row['email'] as String? ?? '',
      subjects: List<String>.from(row['subjects'] as List? ?? const [])),
    row['active'] as bool,
  );
}

abstract class TeacherSource {
  Future<List<TeacherRecord>> load(String instituteId);
  Future<void> save(String instituteId, TeacherDetails details, {String? teacherId});
  Future<void> archive(String instituteId, String teacherId);
}

class TeacherRepository implements TeacherSource {
  TeacherRepository(this.client);
  final SupabaseClient client;
  String _user() => client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  void _verify(String user) {
    if (_user() != user) {
      throw StateError('Session changed');
    }
  }

  @override
  Future<List<TeacherRecord>> load(String instituteId) async {
    final user = _user();
    final records = <TeacherRecord>[];
    String? cursor;
    while (true) {
      _verify(user);
      var query = client.from('teachers').select(
        'id,teacher_code,full_name,phone_e164,email,subjects,active')
        .eq('institute_id', instituteId);
      if (cursor != null) {
        query = query.gt('teacher_code', cursor);
      }
      final rows = await query.order('teacher_code').limit(200);
      _verify(user);
      records.addAll(rows.map(TeacherRecord.fromJson));
      if (rows.length < 200) {
        break;
      }
      cursor = rows.last['teacher_code'] as String;
    }
    return records;
  }

  Future<void> _write(String instituteId, String operation, Map<String, dynamic> payload) async {
    final user = _user();
    final result = await client.rpc('teacher_operation', params: {
      'target_institute_id': instituteId, 'operation': operation, 'payload': payload,
    });
    _verify(user);
    if (result is! Map || result['id'] is! String || result['operation'] != operation) {
      throw StateError('Unexpected operation response');
    }
  }

  @override
  Future<void> save(String instituteId, TeacherDetails details, {String? teacherId}) =>
    _write(instituteId, teacherId == null ? 'CREATE_TEACHER' : 'UPDATE_TEACHER',
      {...details.toJson(), if (teacherId != null) 'teacher_id': teacherId});

  @override
  Future<void> archive(String instituteId, String teacherId) =>
    _write(instituteId, 'ARCHIVE_TEACHER', {'teacher_id': teacherId});
}

String teacherError(Object error) {
  if (error is PostgrestException) {
    if (error.code == '23505') {
      return 'Teacher code already exists, including archived teachers.';
    }
    if (error.code == '42501') {
      return 'Only an active owner administrator can manage teachers.';
    }
    if (error.code == '22023') {
      if (error.message.toLowerCase().contains('assignment')) {
        return 'End current and future teacher assignments before archiving.';
      }
      return 'Invalid teacher details or teacher is no longer editable. Check the directory and inputs.';
    }
    if (error.code == 'PGRST202' || error.code == '42883') {
      return 'Teacher API is unavailable. Contact your backend administrator.';
    }
  }
  return 'Operation could not be confirmed. Refresh and check the directory before retrying.';
}

bool teacherMatches(TeacherRecord record, String search, String status) {
  if (status == 'Active' && !record.active || status == 'Archived' && record.active) {
    return false;
  }
  final term = search.trim().toLowerCase();
  return [record.details.code, record.details.name, ...record.details.subjects]
    .any((value) => value.toLowerCase().contains(term));
}

bool validTeacherPhone(String input) {
  final value = input.trim().replaceAll(RegExp(r'[\s().-]'), '');
  if (value.isEmpty) return input.trim().isEmpty;
  if (RegExp(r'^0[1-9]\d{8}$').hasMatch(value)) return true;
  final canonical = value.startsWith('00') ? '+${value.substring(2)}'
    : value.startsWith('94') ? '+$value' : value;
  if (canonical.startsWith('+94')) {
    return RegExp(r'^\+94[1-9]\d{8}$').hasMatch(canonical);
  }
  return RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(canonical);
}
