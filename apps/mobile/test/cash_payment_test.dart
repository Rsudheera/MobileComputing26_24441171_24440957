import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/payments/data/cash_payment_repository.dart';

Map<String,dynamic> quote()=>{
  'status':'READY','binding':false,'currency':'LKR','student_id':'s1',
  'total_amount':3200,'obligation_count':2,'items':[
    {'obligation_id':'o1','class_id':'c1','period_start':'2026-12-01',
     'period_end':'2027-01-01','amount':1200},
    {'obligation_id':'o2','class_id':'c2','period_start':'2026-12-01',
     'period_end':'2027-01-01','amount':2000},
  ]};
CashIntent intent()=>CashIntent(accountId:'user1',instituteId:'inst1',
  collectorId:'membership1',studentId:'s1',obligationIds:sortedCashIds(['o2','o1']),
  requestId:'f9a5da1b-3163-49d2-b84a-b69759dd09e8',amountCents:320000,
  reference:null,status:CashIntentStatus.prepared);

void main(){
  test('whole and decimal cash amounts round-trip as exact cents',(){
    expect(cashCents('1200.50'),120050);
    expect(centsString(120050),'1200.50');
    expect(cashCents('0.01'),1);
    expect(()=>cashCents('0.001'),throwsFormatException);
    expect(()=>cashCents('0.00'),throwsFormatException);
  });
  test('cash quote validates sum, count and nonbinding status',(){
    final result=CashQuote.parse(quote());
    expect(result.totalCents,320000);
    expect(result.items.length,2);
    final changed=quote()..['total_amount']=3100;
    expect(()=>CashQuote.parse(changed),throwsStateError);
    final binding=quote()..['binding']=true;
    expect(()=>CashQuote.parse(binding),throwsStateError);
  });
  test('cash selection requires 1–50 unique obligations',(){
    expect(sortedCashIds(['b','a']),['a','b']);
    expect(()=>sortedCashIds(['a','a']),throwsFormatException);
    expect(()=>sortedCashIds([]),throwsFormatException);
    expect(()=>sortedCashIds(List.generate(51,(i)=>'$i')),throwsFormatException);
  });
  test('reference trim, empty null and control characters',(){
    expect(normalizeCashReference('  voucher  '),'voucher');
    expect(normalizeCashReference('  '),isNull);
    expect(()=>normalizeCashReference('bad\nref'),throwsFormatException);
  });
  test('intent serialization retains scope, UUID, IDs and unchanged amount',(){
    final original=intent();
    final saved=CashIntent.fromJson(Map<String,dynamic>.from(
      jsonDecode(jsonEncode(original.toJson())) as Map));
    expect(saved.obligationIds,['o1','o2']);
    expect(saved.requestId,original.requestId);
    expect(saved.amountCents,320000);
    expect(saved.collectorId,'membership1');
    expect(saved.copy(status:CashIntentStatus.unknown).requestId,original.requestId);
  });
  test('recording accepts CREATED or EXISTING, recovery accepts COMMITTED',(){
    final result={'transaction':{'id':'tx1','receipt_number':'RCPT-1','amount':3200},
      'allocations':[{'obligation_id':'o1'}],'status':'CREATED'};
    expect(CashReceipt.parse(result,recovery:false).receiptNumber,'RCPT-1');
    result['status']='EXISTING';
    expect(CashReceipt.parse(result,recovery:false).status,'EXISTING');
    result['status']='COMMITTED';
    expect(CashReceipt.parse(result,recovery:true).status,'COMMITTED');
    expect(()=>CashReceipt.parse(result,recovery:false),throwsStateError);
  });
  test('permission conflict remains a reconciliation error',(){
    expect(cashPaymentError(PostgrestException(message:'denied',code:'42501')),
      contains('permission'));
  });
}
