import 'package:supabase_flutter/supabase_flutter.dart';
import 'student_repository.dart';

class Guardian {
  const Guardian({required this.id,required this.name,required this.active,
    this.phone='',this.email=''});
  final String id,name,phone,email;
  final bool active;
  factory Guardian.fromJson(Map<String,dynamic> row)=>Guardian(
    id:row['id'] as String,name:row['full_name'] as String,
    phone:row['phone_e164'] as String? ?? '',email:row['email'] as String? ?? '',
    active:row['active'] as bool);
}

class GuardianLink {
  const GuardianLink({required this.guardianId,required this.active,
    required this.primary,this.relationship=''});
  final String guardianId,relationship;
  final bool active,primary;
  factory GuardianLink.fromJson(Map<String,dynamic> row)=>GuardianLink(
    guardianId:row['guardian_id'] as String,
    active:row['active'] as bool,primary:row['is_primary'] as bool,
    relationship:row['relationship_label'] as String? ?? '');
}

class GuardianDetail {
  const GuardianDetail(this.name,this.phone,this.email);
  final String name,phone,email;
  Map<String,dynamic> toJson()=>{'full_name':name.trim(),
    'phone':phone.trim().isEmpty?null:phone.trim(),
    'email':email.trim().isEmpty?null:email.trim()};
}

String? validateGuardian(GuardianDetail detail) {
  if(detail.name.trim().isEmpty||detail.name.trim().runes.length>200) {
    return 'Guardian name must be 1–200 characters.';
  }
  if(!validPhone(detail.phone)||!validEmail(detail.email)) {
    return 'Enter valid guardian contact details.';
  }
  return null;
}
String? validateRelationship(String label)=>
  label.trim().runes.length>100?'Relationship must be at most 100 characters.':null;

abstract class GuardianSource {
  Future<List<Guardian>> guardians(String instituteId);
  Future<List<GuardianLink>> links(String instituteId,String studentId);
  Future<String> save(String instituteId,GuardianDetail detail,{String? id});
  Future<void> link(String instituteId,String studentId,String guardianId,
    {required String relationship,required bool primary});
  Future<void> unlink(String instituteId,String studentId,String guardianId);
  Future<void> archive(String instituteId,String guardianId);
}

class GuardianRepository implements GuardianSource {
  GuardianRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  void _check(String expected) {
    if(_user()!=expected) throw StateError('Session changed. Refresh access.');
  }
  Future<List<Map<String,dynamic>>> _all(String table,String select,String instituteId,
    {String? studentId}) async {
    final user=_user(),result=<Map<String,dynamic>>[];
    String? cursor;
    while(true) {
      _check(user);
      // Guardian rows have UUID IDs; student_guardians have a composite key.
      if(studentId!=null) {
        var query=client.from(table).select(select).eq('institute_id',instituteId)
          .eq('student_id',studentId);
        if(cursor!=null) query=query.gt('guardian_id',cursor);
        final rows=await query.order('guardian_id').limit(200);
        _check(user);
        result.addAll(rows.map((r)=>Map<String,dynamic>.from(r)));
        if(rows.length<200)break;
        cursor=rows.last['guardian_id'] as String;
      } else {
        var query=client.from(table).select(select).eq('institute_id',instituteId);
        if(cursor!=null)query=query.gt('id',cursor);
        final rows=await query.order('id').limit(200);
        _check(user);
        result.addAll(rows.map((r)=>Map<String,dynamic>.from(r)));
        if(rows.length<200)break;
        cursor=rows.last['id'] as String;
      }
    }
    return result;
  }
  @override
  Future<List<Guardian>> guardians(String instituteId) async {
    final rows=await _all('guardians','id,full_name,phone_e164,email,active',instituteId);
    return rows.map(Guardian.fromJson).toList()
      ..sort((a,b)=>a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }
  @override
  Future<List<GuardianLink>> links(String instituteId,String studentId) async {
    final rows=await _all('student_guardians',
      'guardian_id,relationship_label,is_primary,active',instituteId,studentId:studentId);
    return rows.map(GuardianLink.fromJson).toList();
  }
  Future<Map<String,dynamic>> _write(String instituteId,String operation,Map<String,dynamic> payload) async {
    final user=_user();
    final result=await client.rpc('guardian_operation',params:{
      'target_institute_id':instituteId,'operation':operation,'payload':payload});
    _check(user);
    if(result is! Map||result['operation']!=operation||result['id'] is! String) {
      throw StateError('Guardian operation could not be confirmed');
    }
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<String> save(String instituteId,GuardianDetail detail,{String? id}) async {
    final op=id==null?'CREATE_GUARDIAN':'UPDATE_GUARDIAN';
    final response=await _write(instituteId,op,{
      ...detail.toJson(),if(id!=null)'guardian_id':id});
    return response['id'] as String;
  }
  @override
  Future<void> link(String instituteId,String studentId,String guardianId,
    {required String relationship,required bool primary}) async {
    await _write(instituteId,'LINK_GUARDIAN',{'student_id':studentId,
      'guardian_id':guardianId,'relationship_label':relationship.trim(),
      'is_primary':primary});
  }
  @override
  Future<void> unlink(String instituteId,String studentId,String guardianId) async {
    await _write(instituteId,'UNLINK_GUARDIAN',{'student_id':studentId,'guardian_id':guardianId});
  }
  @override
  Future<void> archive(String instituteId,String guardianId) async {
    await _write(instituteId,'ARCHIVE_GUARDIAN',{'guardian_id':guardianId});
  }
}

String guardianError(Object error) {
  if(error is PostgrestException) {
    if(error.code=='42501')return 'Guardian operation denied. Refresh institute access.';
    if(error.code=='23505')return 'Only one active primary guardian is allowed per student. Unset the current primary first.';
    if(error.code=='22023')return 'Change blocked. Check linked students and revoke active notification recipients before changing contact details or unlinking.';
    if(error.code=='PGRST202'||error.code=='42883')return 'Guardian service unavailable. Confirm backend deployment.';
  }
  return 'Operation could not be confirmed. Refresh guardian records before retrying.';
}
