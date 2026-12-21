import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_attendance_register_repository.dart';

Map<String,dynamic> student({String status='PRESENT',
    String payment='PAID',String code='S01'})=>{
  'student_id':'student-$code','student_code':code,
  'student_name':'Synthetic Student','student_active':true,
  'enrolment_id':'enrolment-1','date_eligible':true,
  'attendance_status':status,
  'attendance_id':status=='NOT_MARKED'?null:'attendance-$code',
  'method':status=='NOT_MARKED'?null:'QR_SCAN',
  'recorded_at':status=='NOT_MARKED'?null:'2026-12-18T10:00:00Z',
  'recorded_by_membership_id':status=='NOT_MARKED'?null:'staff-1',
  'card_id':status=='NOT_MARKED'?null:'card-1',
  'obligation_id':'obligation-1',
  'payment_status':payment,'coverage_snapshot_includes_date':true,
  'correction_version':0,
};

Map<String,dynamic> payload({bool more=false,bool available=true})=>{
  'institute_id':'i','class_id':'c','session_id':'s',
  'class_name':'Maths','class_archived':false,
  'session_date':'2026-12-18','session_status':available?'SCHEDULED':'CANCELLED',
  'finalised_at':null,'register_available':available,
  'new_check_in_window_open':available,'timezone':'Asia/Colombo',
  'summary':{
    'roster_count':available?3:0,
    'date_eligible_count':available?3:0,
    'present_count':available?1:0,
    'not_marked_count':available?2:0,
    'absent_count':0,
  },
  'matched_count':available?3:0,
  'items':available?[student(),student(status:'NOT_MARKED',payment:'UNPAID',code:'S02')]:[],
  'has_more':more,
  'next_cursor':more?{'after_student_code':'S02','after_student_id':'student-S02'}:null,
};

SessionAttendancePage parse(Map<String,dynamic> data)=>
  SessionAttendancePage.fromJson(data,
    instituteId:'i',classId:'c',sessionId:'s');

void main(){
  test('paged register keeps full summary and separate payment status',(){
    final page=parse(payload(more:true));
    expect(page.available,true);
    expect(page.summary.roster,3);
    expect(page.summary.present,1);
    expect(page.summary.notMarked,2);
    expect(page.students.length,2);
    expect(page.students.last.status,'NOT_MARKED');
    expect(page.students.last.paymentStatus,'UNPAID');
    expect(page.cursor?.code,'S02');
    expect(page.hasMore,true);
  });

  test('cancelled session has no roster or automatic absence',(){
    final page=parse(payload(available:false));
    expect(page.available,false);
    expect(page.students,isEmpty);
    expect(page.summary.absent,0);
    expect(page.hasMore,false);
  });

  test('wrong tenant, class or session is rejected',(){
    for(final field in ['institute_id','class_id','session_id']){
      expect(()=>parse({...payload(),field:'other'}),throwsFormatException);
    }
  });

  test('inconsistent pagination fails closed',(){
    expect(()=>parse({...payload(),'has_more':true}),throwsFormatException);
    expect(()=>parse({...payload(more:true),'next_cursor':null}),
      throwsFormatException);
    expect(()=>parse({...payload(more:true),
      'next_cursor':{'after_student_code':'S02'}}),throwsFormatException);
  });

  test('rejects private or malformed student statuses',(){
    expect(()=>parse({...payload(),'items':[student(status:'INVALID')]}),
      throwsFormatException);
    expect(()=>parse({...payload(),'items':[student(payment:'UNKNOWN')]}),
      throwsFormatException);
    expect(()=>parse({...payload(),'items':[student(
      status:'NOT_MARKED')..['attendance_id']='not-null']}),throwsFormatException);
  });

  test('supports corrected historical ABSENT with immutable evidence',(){
    final corrected=student(status:'ABSENT')..['correction_version']=2;
    final page=parse({...payload(),'items':[corrected]});
    expect(page.students.single.status,'ABSENT');
    expect(page.students.single.correctionVersion,2);
    expect(page.students.single.method,'QR_SCAN');
  });

  test('summary rejects negative and malformed counts',(){
    expect(()=>parse({...payload(),'summary':{
      ...(payload()['summary'] as Map<String,dynamic>),
      'present_count':-1,
    }}),throwsFormatException);
  });

  test('error text never guesses missing attendance',(){
    expect(attendanceRegisterFailure(StateError('offline')),
      contains('Unable to load'));
  });
}
