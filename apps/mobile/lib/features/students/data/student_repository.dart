import 'package:supabase_flutter/supabase_flutter.dart';

class Student {
  const Student(this.id,this.code,this.name,this.phone,this.email,this.active,
    this.guardianCount,this.primaryGuardian,this.purposes,this.duplicate,
    [this.currentClassCount=0,this.upcomingClassCount=0]);
  final String id,code,name,phone,email;
  final bool active,duplicate;
  final int guardianCount;
  final int currentClassCount,upcomingClassCount;
  final String? primaryGuardian;
  // Null = recipient summary unavailable, not "no recipients".
  final List<String>? purposes;
  factory Student.fromJson(Map<String,dynamic> r) {
    final g=r['primary_guardian'];
    return Student(r['id'] as String,r['student_code'] as String,r['full_name'] as String,
      r['phone_e164'] as String? ?? '',r['email'] as String? ?? '',r['active'] as bool,
      (r['active_guardian_count'] as num?)?.toInt() ?? 0,
      g is Map ? (g['full_name'] as String? ?? g['name'] as String?) : null,
      (r['configured_purposes'] as List?)?.map((v)=>v.toString()).toList(),
      (r['duplicate_warning'] as Map?)?['possible_duplicate']==true,
      (r['current_class_count'] as num?)?.toInt()??0,
      (r['upcoming_class_count'] as num?)?.toInt()??0);
  }
}
class StudentPage {
  const StudentPage(this.items,this.next,this.more);
  final List<Student> items;
  final String? next;
  final bool more;
  factory StudentPage.fromJson(Map<String,dynamic> r)=>StudentPage(
    (r['items'] as List? ?? []).map((v)=>Student.fromJson(Map<String,dynamic>.from(v as Map))).toList(),
    r['next_after_code'] as String?,r['has_more']==true);
}
class StudentDetails {
  const StudentDetails(this.code,this.name,this.phone,this.email);
  final String code,name,phone,email;
  Map<String,dynamic> toJson()=>{'student_code':code.trim().toUpperCase(),
    'full_name':name.trim(),'phone':phone.trim().isEmpty?null:phone.trim(),
    'email':email.trim().isEmpty?null:email.trim()};
}
class GuardianDetails {
  const GuardianDetails(this.name,this.phone,this.email,this.relationship);
  final String name,phone,email,relationship;
  Map<String,dynamic> toJson()=>{'guardian':{'full_name':name.trim(),
    'phone':phone.trim(),'email':email.trim().isEmpty?null:email.trim()},
    'relationship_label':relationship.trim(),'is_primary':true};
}
class RegistrationResult {
  const RegistrationResult(this.duplicate,this.missing);
  final bool duplicate;
  final List<String> missing;
  factory RegistrationResult.fromJson(Map<String,dynamic> r)=>RegistrationResult(
    (r['duplicate_warning'] as Map?)?['possible_duplicate']==true,
    (r['missing_purposes'] as List? ?? []).map((v)=>v.toString()).toList());
}
abstract class StudentSource {
  Future<StudentPage> directory(String institute,{required String search,required String status,String? after});
  Future<RegistrationResult> register(String institute,StudentDetails student,GuardianDetails guardian);
  Future<bool> update(String institute,String id,StudentDetails student);
  Future<void> archive(String institute,String id);
}
class StudentRepository implements StudentSource {
  StudentRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));
  void _check(String user) {if(_user()!=user) throw StateError('Session changed');}
  Future<Map<String,dynamic>> _rpc(String name,Map<String,dynamic> args) async {
    final user=_user();
    final result=await client.rpc(name,params:args);
    _check(user);
    if(result is! Map) throw StateError('Unexpected response');
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<StudentPage> directory(String institute,{required String search,required String status,String? after}) async {
    final result=await _rpc('student_directory',{'target_institute_id':institute,
      'search_text':search,'status_filter':status,'after_code':after,'page_size':50});
    final page=StudentPage.fromJson(result);
    if(page.more && (page.next==null||page.next!.isEmpty)) throw StateError('Missing directory cursor');
    return page;
  }
  @override
  Future<RegistrationResult> register(String institute,StudentDetails student,GuardianDetails guardian) async {
    final r=await _rpc('register_student',{'target_institute_id':institute,
      'payload':{'student':student.toJson(),'guardians':[guardian.toJson()],
        'recipients':<Map<String,dynamic>>[]}});
    if(r['operation']!='REGISTER_STUDENT'||r['id'] is! String) throw StateError('Registration not confirmed');
    return RegistrationResult.fromJson(r);
  }
  Future<Map<String,dynamic>> _operation(String institute,String operation,Map<String,dynamic> payload) async {
    final r=await _rpc('student_operation',{'target_institute_id':institute,
      'operation':operation,'payload':payload});
    if(r['operation']!=operation||r['id'] is! String) throw StateError('Change not confirmed');
    return r;
  }
  @override
  Future<bool> update(String institute,String id,StudentDetails student) async {
    final r=await _operation(institute,'UPDATE_STUDENT',{...student.toJson(),'student_id':id});
    return (r['duplicate_warning'] as Map?)?['possible_duplicate']==true;
  }
  @override
  Future<void> archive(String institute,String id) async {
    await _operation(institute,'ARCHIVE_STUDENT',{'student_id':id});
  }
}
String studentError(Object e) {
  if(e is PostgrestException) {
    if(e.code=='42501') return 'Permission denied. Refresh your institute access.';
    if(e.code=='23505') return 'Duplicate code or primary guardian. Check existing records.';
    if(e.code=='22023') return 'Invalid or blocked change. Check contacts, recipients, guardians and enrolments.';
    if(e.code=='PGRST202'||e.code=='42883') return 'Student service unavailable. Confirm deployment.';
  }
  return 'Operation could not be confirmed. Refresh the directory before retrying.';
}
bool validPhone(String text,{bool required=false}) {
  var p=text.trim().replaceAll(RegExp(r'[\s().-]'),'');
  if(p.isEmpty) return !required;
  if(RegExp(r'^0[1-9][0-9]{8}$').hasMatch(p)) return true;
  if(p.startsWith('00')) p='+${p.substring(2)}';
  if(RegExp(r'^94[1-9][0-9]{8}$').hasMatch(p)) p='+$p';
  if(p.startsWith('+94')) return RegExp(r'^\+94[1-9][0-9]{8}$').hasMatch(p);
  return RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(p);
}
bool validEmail(String v)=>v.trim().isEmpty ||
  (v.trim().length<=254 && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v.trim()));
