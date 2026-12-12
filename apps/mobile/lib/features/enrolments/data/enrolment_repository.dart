import 'package:supabase_flutter/supabase_flutter.dart';

String dateOnly(DateTime value) =>
  '${value.year.toString().padLeft(4,'0')}-${value.month.toString().padLeft(2,'0')}-${value.day.toString().padLeft(2,'0')}';

bool validEnrolmentDates(String start,String? end,String today) =>
  start.compareTo(today)>=0 && (end==null || end.compareTo(start)>0);

class EnrolmentRecord {
  const EnrolmentRecord({required this.id,required this.classId,
    required this.classCode,required this.className,required this.start,
    this.end,required this.status,required this.coverage,this.classArchived=false});
  final String id,classId,classCode,className,start,status,coverage;
  final String? end;
  final bool classArchived;
  factory EnrolmentRecord.fromJson(Map<String,dynamic> row)=>EnrolmentRecord(
    id:row['id'] as String,classId:row['class_id'] as String,
    classCode:row['class_code'] as String,className:row['class_name'] as String,
    start:row['start_date'] as String,end:row['end_date'] as String?,
    status:row['status'] as String,coverage:row['coverage'] as String,
    classArchived:row['class_archived'] as bool? ?? false);
  bool get open => status=='ACTIVE';
}

class EnrolmentPage {
  const EnrolmentPage(this.items,this.asOf,this.more,this.nextStart,this.nextId);
  final List<EnrolmentRecord> items;
  final String asOf;
  final bool more;
  final String? nextStart,nextId;
  factory EnrolmentPage.fromJson(Map<String,dynamic> row) {
    final cursor=row['next_cursor'];
    final next=cursor is Map ? cursor : const <String,dynamic>{};
    final page=EnrolmentPage(
      (row['items'] as List).map((v)=>EnrolmentRecord.fromJson(Map<String,dynamic>.from(v as Map))).toList(),
      row['as_of'] as String,row['has_more'] as bool,
      next['after_start_date'] as String?,next['after_id'] as String?);
    if(page.more&&(page.nextStart==null||page.nextId==null)) {
      throw StateError('Incomplete enrolment history cursor');
    }
    return page;
  }
}

abstract class EnrolmentSource {
  Future<EnrolmentPage> history(String institute,String student,
    {required String asOf,required String filter,String? afterStart,String? afterId});
  Future<void> create(String institute,String student,String classId,String start,String? end);
  Future<void> close(String institute,String enrolmentId,String operation,String end);
}

class EnrolmentRepository implements EnrolmentSource {
  EnrolmentRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  void _verify(String user) {
    if(_user()!=user) { throw StateError('Session changed'); }
  }
  @override
  Future<EnrolmentPage> history(String institute,String student,
    {required String asOf,required String filter,String? afterStart,String? afterId}) async {
    final user=_user();
    final result=await client.rpc('student_enrolment_history',params:{
      'target_institute_id':institute,'target_student_id':student,
      'as_of':asOf,'coverage_filter':filter,'after_start_date':afterStart,
      'after_id':afterId,'page_size':50});
    _verify(user);
    if(result is! Map) { throw StateError('Unexpected enrolment history response'); }
    return EnrolmentPage.fromJson(Map<String,dynamic>.from(result));
  }
  Future<void> _write(String institute,String operation,Map<String,dynamic> payload) async {
    final user=_user();
    final response=await client.rpc('enrolment_operation',params:{
      'target_institute_id':institute,'operation':operation,'payload':payload});
    _verify(user);
    if(response is! Map||response['id'] is! String||
        response['operation']!=operation) {
      throw StateError('Enrolment operation could not be confirmed');
    }
  }
  @override
  Future<void> create(String institute,String student,String classId,String start,String? end)=>
    _write(institute,'CREATE_ENROLMENT',{'student_id':student,
      'class_id':classId,'start_date':start,'end_date':end});
  @override
  Future<void> close(String institute,String enrolmentId,String operation,String end) {
    if(operation!='WITHDRAW_ENROLMENT'&&operation!='COMPLETE_ENROLMENT') {
      throw ArgumentError('Unsupported enrolment operation');
    }
    return _write(institute,operation,{'enrolment_id':enrolmentId,'end_date':end});
  }
}

String enrolmentError(Object error) {
  if(error is PostgrestException) {
    if(error.code=='23P01'&&error.details=='ENROLMENT_PERIOD_CONFLICT') {
      return 'This student already has overlapping dates in that class. Review history before retrying.';
    }
    if(error.code=='42501') {
      return 'Enrolment permission denied. Refresh access.';
    }
    if(error.code=='22023') {
      return 'Enrolment rejected. Check student/class status, dates, cutoff and existing history.';
    }
    if(error.code=='PGRST202'||error.code=='42883') {
      return 'Enrolment service unavailable. Confirm development deployment.';
    }
  }
  return 'Enrolment change could not be confirmed. Refresh history before retrying; do not submit again blindly.';
}
