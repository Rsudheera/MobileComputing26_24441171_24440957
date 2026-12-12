import 'package:supabase_flutter/supabase_flutter.dart';

class RosterStudent {
  const RosterStudent({required this.enrolmentId,required this.studentId,
    required this.studentCode,required this.name,required this.studentActive,
    required this.start,required this.status,this.end});
  final String enrolmentId,studentId,studentCode,name,start,status;
  final bool studentActive;
  final String? end;

  factory RosterStudent.fromJson(Map<String,dynamic> row)=>RosterStudent(
    enrolmentId:row['enrolment_id'] as String,
    studentId:row['student_id'] as String,
    studentCode:row['student_code'] as String,
    name:row['full_name'] as String,
    studentActive:row['student_active'] as bool,
    start:row['start_date'] as String,
    end:row['end_date'] as String?,
    status:row['status'] as String);
}

class ClassRosterPage {
  const ClassRosterPage({required this.items,required this.asOf,
    required this.classCode,required this.className,required this.archived,
    required this.hasMore,this.nextCode});
  final List<RosterStudent> items;
  final String asOf,classCode,className;
  final bool archived,hasMore;
  final String? nextCode;
  factory ClassRosterPage.fromJson(Map<String,dynamic> response) {
    final klass=Map<String,dynamic>.from(response['class'] as Map);
    final page=ClassRosterPage(
      items:(response['items'] as List).map((row)=>
        RosterStudent.fromJson(Map<String,dynamic>.from(row as Map))).toList(),
      asOf:response['as_of'] as String,
      classCode:klass['class_code'] as String,
      className:klass['name'] as String,
      archived:klass['archived'] as bool,
      hasMore:response['has_more'] as bool,
      nextCode:response['next_after_code'] as String?);
    if(page.hasMore&&(page.nextCode==null||page.nextCode!.isEmpty)){
      throw StateError('Missing class roster cursor');
    }
    return page;
  }
}

abstract class ClassRosterSource {
  Future<ClassRosterPage> load(String instituteId,String classId,{
    required String asOf,required String search,String? afterCode});
}

class ClassRosterRepository implements ClassRosterSource {
  ClassRosterRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));

  @override
  Future<ClassRosterPage> load(String instituteId,String classId,{
    required String asOf,required String search,String? afterCode}) async {
    final user=_user();
    final response=await client.rpc('class_roster',params:{
      'target_institute_id':instituteId,'target_class_id':classId,
      'as_of':asOf,'search_text':search,'after_code':afterCode,'page_size':50});
    if(_user()!=user){throw StateError('Session changed');}
    if(response is! Map){throw StateError('Unexpected class roster response');}
    return ClassRosterPage.fromJson(Map<String,dynamic>.from(response));
  }
}

String rosterError(Object error){
  if(error is PostgrestException){
    if(error.code=='42501'){
      return 'You do not have permission to view this class roster.';
    }
    if(error.code=='22023'){
      return 'The class roster request was rejected. Check the class and date.';
    }
  }
  return 'Unable to confirm class roster results. Refresh to retry.';
}
