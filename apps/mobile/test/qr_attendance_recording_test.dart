import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/qr_attendance_repository.dart';

const institute='institute-1',classId='class-1',sessionId='session-1';

Map<String,dynamic> attendanceRow({String method='QR_SCAN'})=>{
  'id':'attendance-1','institute_id':institute,'class_id':classId,
  'session_id':sessionId,'student_id':'student-1',
  'enrolment_id':'enrolment-1','obligation_id':'obligation-1',
  'card_id':method=='MANUAL_ROSTER'?null:'card-1',
  'status':'PRESENT','method':method,
  'recorded_by_membership_id':'staff-1','recorded_at':'2026-12-18T07:00:00Z',
};

Map<String,dynamic> success(String status,{String method='QR_SCAN'})=>{
  'status':status,'valid':true,'recorded':true,
  'created':status=='RECORDED',
  'attendance':attendanceRow(method:method),
  'student_code':'S001','student_name':'Synthetic Student',
};

Map<String,dynamic> rejected(String status)=>{
  'status':status,'valid':false,'binding':false,
  'recorded':false,'created':false,'attendance':null,
};

QrAttendanceResult parse(Map<String,dynamic> value)=>
  QrAttendanceResult.fromJson(value,instituteId:institute,
    classId:classId,sessionId:sessionId);

void main(){
  test('RECORDED must contain server-confirmed original QR Present record',(){
    final result=parse(success('RECORDED'));
    expect(result.confirmed,true);
    expect(result.created,true);
    expect(result.status,'RECORDED');
    expect(result.attendanceId,'attendance-1');
    expect(result.studentCode,'S001');
    expect(result.method,'QR_SCAN');
    expect(qrAttendanceMessage(result),contains('Present recorded'));
  });

  test('ALREADY_MARKED retains existing manual evidence and created false',(){
    final result=parse(success('ALREADY_MARKED',method:'MANUAL_ROSTER'));
    expect(result.confirmed,true);
    expect(result.created,false);
    expect(result.method,'MANUAL_ROSTER');
    expect(qrAttendanceMessage(result),contains('Already marked'));
  });

  test('CHECK_IN_NOT_OPEN is rejected and never presented as Present',(){
    final result=parse(rejected('CHECK_IN_NOT_OPEN'));
    expect(result.confirmed,false);
    expect(result.attendanceId,isNull);
    expect(qrAttendanceMessage(result),contains('not open'));
  });

  test('invalid, replaced and wrong-class tokens fail closed',(){
    for(final status in ['INVALID_TOKEN','REPLACED','REVOKED','WRONG_CLASS',
      'WRONG_INSTITUTE','PAYMENT_REQUIRED','OUTSIDE_COVERAGE']){
      final result=parse(rejected(status));
      expect(result.confirmed,false);
      expect(result.recorded,false);
      expect(result.studentName,isNull);
    }
  });

  test('rejected response never exposes student details or attendance row',(){
    expect(()=>parse({...rejected('UNKNOWN_CARD'),'student_name':'private'}),
      throwsFormatException);
    expect(()=>parse({...rejected('WRONG_INSTITUTE'),
      'attendance':attendanceRow()}),throwsFormatException);
  });

  test('mismatched institute, class, session and unknown success fields fail',(){
    expect(()=>parse(success('RECORDED')..['attendance']={
      ...attendanceRow(),'session_id':'foreign',
    }),throwsFormatException);
    expect(()=>parse({...success('RECORDED'),
      'attendance':{...attendanceRow(),'institute_id':'foreign'}}),
      throwsFormatException);
    expect(()=>parse({...success('RECORDED'),
      'attendance':{...attendanceRow(),'class_id':'foreign'}}),
      throwsFormatException);
    expect(()=>parse({...success('RECORDED'),'recorded':false}),
      throwsFormatException);
    expect(()=>parse({...success('RECORDED'),'created':false}),
      throwsFormatException);
  });

  test('only newly recorded attendance may use QR_SCAN method',(){
    expect(()=>parse(success('RECORDED',method:'MANUAL_ROSTER')),
      throwsFormatException);
    expect(()=>parse(success('RECORDED',method:'UNKNOWN_METHOD')),
      throwsFormatException);
  });

  test('unexpected response status cannot be confirmed',(){
    expect(()=>parse({'status':'VALID','recorded':true,'created':true}),
      throwsFormatException);
    expect(()=>parse({...rejected('CHECK_IN_NOT_OPEN'),'binding':true}),
      throwsFormatException);
    expect(()=>parse({...rejected('CHECK_IN_NOT_OPEN'),'created':true}),
      throwsFormatException);
  });

  test('unknown network outcome must not be represented as failure-to-record',(){
    final message=qrAttendanceFailure(StateError('network interrupted'));
    expect(message,contains('outcome unknown'));
    expect(message,contains('session register'));
    expect(message,contains('Do not assume Present'));
  });
}
