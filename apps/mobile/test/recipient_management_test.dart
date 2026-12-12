import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/students/data/recipient_repository.dart';

void main(){
  test('recipient parsing preserves active and superseded history',(){
    final current=RecipientRecord.fromJson({'id':'1','purpose':'PAYMENT',
      'recipient_type':'GUARDIAN','guardian_id':'g1','channel':'SMS',
      'permission_status':'RECORDED','active':true});
    final old=RecipientRecord.fromJson({'id':'2','purpose':'PAYMENT',
      'recipient_type':'STUDENT','channel':'SMS','permission_status':'REVOKED','active':false});
    expect(current.active,isTrue);
    expect(current.guardianId,'g1');
    expect(old.active,isFalse);
  });
  test('attendance requires recorded guardian SMS and verified contact',(){
    const valid=RecipientChoice(purpose:'ATTENDANCE',type:'GUARDIAN',
      channel:'SMS',permission:'RECORDED',contactVerified:true,guardianId:'g1');
    expect(valid.validate(),isNull);
    expect(valid.payload('s1')['guardian_id'],'g1');
    expect(const RecipientChoice(purpose:'ATTENDANCE',type:'STUDENT',
      channel:'SMS',permission:'RECORDED',contactVerified:true).validate(),isNotNull);
    expect(const RecipientChoice(purpose:'ATTENDANCE',type:'GUARDIAN',
      channel:'SMS',permission:'NOT_REQUIRED',contactVerified:true,guardianId:'g1').validate(),isNotNull);
    expect(const RecipientChoice(purpose:'ATTENDANCE',type:'GUARDIAN',
      channel:'SMS',permission:'RECORDED',contactVerified:false,guardianId:'g1').validate(),isNotNull);
  });
  test('card channels and student payload are restricted',(){
    const ok=RecipientChoice(purpose:'CARD',type:'STUDENT',channel:'EMAIL',
      permission:'NOT_REQUIRED',contactVerified:true);
    expect(ok.validate(),isNull);
    expect(ok.payload('s1').containsKey('guardian_id'),isFalse);
    expect(const RecipientChoice(purpose:'CARD',type:'STUDENT',channel:'SMS',
      permission:'RECORDED',contactVerified:true).validate(),isNotNull);
    expect(const RecipientChoice(purpose:'PAYMENT',type:'STUDENT',channel:'EMAIL',
      permission:'RECORDED',contactVerified:true).validate(),isNotNull);
  });
  test('permission and validation errors map safely',(){
    expect(recipientError(PostgrestException(message:'denied',code:'42501')),contains('permission denied'));
    expect(recipientError(PostgrestException(message:'bad',code:'22023')),contains('Check'));
  });
}
