import 'package:supabase_flutter/supabase_flutter.dart';

class ClassRecord {
  const ClassRecord(this.id, this.details, this.archived);
  final String id;
  final ClassDetails details;
  final bool archived;
  factory ClassRecord.fromJson(Map<String, dynamic> row) => ClassRecord(
    row['id'] as String,
    ClassDetails(name: row['name'] as String, code: row['class_code'] as String,
      subject: row['subject'] as String, grade: row['grade_level'] as String? ?? '',
      batch: row['batch'] as String? ?? '', capacity: row['capacity'] as int?),
    row['archived_at'] != null,
  );
}

class ClassDetails {
  const ClassDetails({required this.name, required this.code, required this.subject,
    this.grade = '', this.batch = '', this.capacity});
  final String name, code, subject, grade, batch;
  final int? capacity;
  Map<String, dynamic> toJson() => {
    'name': name.trim(), 'class_code': code.trim().toUpperCase(),
    'subject': subject.trim(), 'grade_level': grade.trim().isEmpty ? null : grade.trim(),
    'batch': batch.trim().isEmpty ? null : batch.trim(), 'capacity': capacity,
  };
}

abstract class ClassSource {
  Future<List<ClassRecord>> load(String instituteId);
  Future<void> save(String instituteId, ClassDetails details, {String? classId});
  Future<void> archive(String instituteId, String classId);
}

class ClassRepository implements ClassSource {
  ClassRepository(this.client);
  final SupabaseClient client;
  String _user() => client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  void _verify(String user) {
    if (_user() != user) {
      throw StateError('Session changed');
    }
  }

  @override
  Future<List<ClassRecord>> load(String instituteId) async {
    final user = _user();
    final records = <ClassRecord>[];
    String? cursor;
    while (true) {
      _verify(user);
      var query = client.from('classes').select(
        'id,name,class_code,subject,grade_level,batch,capacity,archived_at')
        .eq('institute_id', instituteId);
      if (cursor != null) {
        query = query.gt('id', cursor);
      }
      final rows = await query.order('id').limit(200);
      _verify(user);
      records.addAll(rows.map(ClassRecord.fromJson));
      if (rows.length < 200) {
        break;
      }
      cursor = rows.last['id'] as String;
    }
    records.sort((a,b) => a.details.name.toLowerCase().compareTo(b.details.name.toLowerCase()));
    return records;
  }

  Future<void> _write(String instituteId, String operation, Map<String,dynamic> payload) async {
    final user = _user();
    final result = await client.rpc('class_operation', params: {
      'target_institute_id': instituteId, 'operation': operation, 'payload': payload,
    });
    _verify(user);
    if (result is! Map || result['id'] is! String || result['operation'] != operation) {
      throw StateError('Unexpected operation response');
    }
  }

  @override
  Future<void> save(String instituteId, ClassDetails details, {String? classId}) =>
    _write(instituteId, classId == null ? 'CREATE_CLASS' : 'UPDATE_CLASS',
      {...details.toJson(), if (classId != null) 'class_id': classId});

  @override
  Future<void> archive(String instituteId, String classId) =>
    _write(instituteId, 'ARCHIVE_CLASS', {'class_id': classId});
}

String classError(Object error) {
  if (error is PostgrestException) {
    if (error.code == 'PGRST202' || error.code == '42883') {
      return 'Class write API is unavailable. Contact your backend administrator.';
    }
    if (error.code == '23505') {
      return 'Class code already exists. Refresh and check the catalogue.';
    }
    if (error.code == '42501') {
      return 'You do not have permission to change this class.';
    }
    if (error.code == '22023' && error.message.contains('Resolve scheduled sessions')) {
      return 'Resolve scheduled sessions before archiving this class.';
    }
  }
  return 'Operation could not be confirmed. Refresh and check the catalogue before retrying.';
}
