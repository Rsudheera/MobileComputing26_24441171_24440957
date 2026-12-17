import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/cards/data/class_card_repository.dart';

Map<String,dynamic> card({String status='ACTIVE',int version=1})=>{
  'card_id':'card-1','obligation_id':'fee-1','version':version,
  'card_status':status,'issued_at':'2026-12-17T08:00:00Z',
  'closed_at':null,'close_reason':null,'replaces_card_id':null,
};
void main(){
  test('decode lifecycle and period without retaining raw QR token',(){
    final value={...card(),'status':'CREATED','qr_token':'a'*64,
      'student_name':'Synthetic Student','teacher_names':['Synthetic Teacher'],
      'payment_completion_date':'2026-12-17','period_start':'2026-12-01',
      'period_end':'2027-01-01'};
    final parsed=CardActionResult.fromJson(value);
    expect(parsed.action,'CREATED');
    expect(parsed.card.version,1);
    expect(parsed.tokenAvailable,true);
    expect(parsed.teacherNames,['Synthetic Teacher']);
  });
  test('metadata-only EXISTING response is permitted',(){
    final value={...card(status:'REPLACED',version:2),
      'status':'EXISTING','qr_token':null};
    final parsed=CardActionResult.fromJson(value);
    expect(parsed.tokenAvailable,false);
    expect(parsed.card.status,'REPLACED');
  });
  test('reject malformed one-time token',(){
    final value={...card(),'status':'CREATED','qr_token':'not-a-token'};
    expect(()=>CardActionResult.fromJson(value),throwsStateError);
  });
  test('history pagination cursor and immutable card chain metadata',(){
    final page=CardHistoryPage.fromJson({
      'items':[card(version:2),card(status:'REPLACED')],
      'has_more':true,'next_before_version':1});
    expect(page.nextVersion,1);
    expect(page.items.first.version,2);
    expect(()=>CardHistoryPage.fromJson({
      'items':[],'has_more':true,'next_before_version':null}),throwsStateError);
  });
  test('reason codes match backend contracts',(){
    expect(cardReplaceReasons,contains('DELIVERY_FAILED'));
    expect(cardRevokeReasons,contains('ADMIN_CANCELLED'));
    expect(cardRevokeReasons, isNot(contains('DELIVERY_FAILED')));
  });
  test('unauthorized access reports safe message',(){
    expect(cardError(PostgrestException(message:'denied',code:'42501')),
      contains('access denied'));
  });
}
