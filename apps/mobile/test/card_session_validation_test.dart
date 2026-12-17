import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/cards/data/card_validation_repository.dart';

Map<String,dynamic> validResponse()=>{
  'status':'VALID','valid':true,'binding':false,
  'institute_id':'i','class_id':'c','session_id':'s',
  'session_date':'2026-12-18','session_is_today':false,
  'student_id':'student-id','student_code':'ST01','student_name':'Synthetic Student',
  'card_id':'card-id','card_version':1,'obligation_id':'obligation-id',
  'enrolment_id':'enrolment-id','checked_at':'2026-12-17T10:00:00Z',
  'period_start':'2026-12-01','period_end':'2027-01-01',
};
CardValidationResult parse(Map<String,dynamic> value)=>
  CardValidationResult.fromJson(value,
    institute:'i',classId:'c',sessionId:'s');
void main(){
  test('only exact 64 lower-case hex raw QR is recognized',(){
    expect(isScannableToken('f'*64),true);
    expect(isScannableToken('F'*64),false);
    expect(isScannableToken('f'*63),false);
    expect(isScannableToken(' ${'f'*64}'),false);
    expect(isScannableToken('https://example.com/${'f'*64}'),false);
    expect(isScannableToken(null),false);
  });
  test('VALID is nonbinding and selected-context bound',(){
    final result=parse(validResponse());
    expect(result.valid,true);
    expect(result.binding,false);
    expect(result.studentCode,'ST01');
    expect(result.sessionIsToday,false);
    expect(cardValidationMessage(result.status),contains('NOT been recorded'));
  });
  test('negative response has no student/card fields',(){
    final bad={'status':'WRONG_INSTITUTE','valid':false,'binding':false};
    final rejected=parse(bad);
    expect(rejected.valid,false);
    expect(rejected.studentId,isNull);
    expect(rejected.studentName,isNull);
    expect(()=>parse({...bad,'student_id':'leaked'}),throwsFormatException);
  });
  test('unexpected status or wrong bool binding rejected',(){
    expect(()=>parse({'status':'SOMETHING','valid':false,'binding':false}),
      throwsFormatException);
    expect(()=>parse({...validResponse(),'binding':true}),throwsFormatException);
    expect(()=>parse({...validResponse(),'valid':false}),throwsFormatException);
  });
  test('cross-session and wrong-institute VALID cannot be displayed',(){
    expect(()=>parse({...validResponse(),'session_id':'foreign'}),
      throwsFormatException);
    expect(()=>parse({...validResponse(),'institute_id':'foreign'}),
      throwsFormatException);
  });
  test('all backend negative statuses have human-readable feedback',(){
    for(final status in cardValidationStatuses.where((x)=>x!='VALID')){
      final result=parse({'status':status,'valid':false,'binding':false});
      expect(result.status,status);
      expect(cardValidationMessage(status),isNotEmpty);
    }
  });
  test('transport failure never claims an invalid or valid card',(){
    expect(cardValidationFailure(StateError('offline')),contains('Unable'));
    expect(cardValidationMessage('REVOKED'),contains('revoked'));
  });
}
