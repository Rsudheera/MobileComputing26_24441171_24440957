import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/payments/data/fee_obligation_repository.dart';

Map<String,dynamic> entry(String status)=>{'id':'o1','student_id':'s1',
  'student_code':'S-1','student_name':'Synthetic Student','class_id':'c1',
  'class_code':'M1','class_name':'Math','period_start':'2026-12-01',
  'period_end':'2027-01-01','due_date':'2026-12-15',
  'amount':2000,'paid_amount':status=='PAID'?2000:0,
  'outstanding_amount':status=='PAID'?0:2000,
  'settlement_status':status,'due_status':status=='PAID'?'PAID':'OVERDUE'};

Map<String,dynamic> response({bool more=false,String basis='PAYMENT_ALLOCATIONS'})=>{
  'balance_basis':basis,'payments_supported':true,'currency':'LKR',
  'as_of_date':'2026-12-16','items':[entry('PAID')],'has_more':more,
  'next_cursor':more?{'after_due_date':'2026-12-15','after_id':'o1'}:null,
  'summary':{'obligation_count':2,'paid_count':1,'outstanding_count':1,
    'overdue_count':1,'zero_fee_count':0,'generated_total':4000,
    'paid_total':2000,'outstanding_total':2000,'overdue_total':2000}};

void main(){
  test('money display preserves decimals without floating arithmetic',(){
    expect(lkrAmount('1200.5'),'1200.50');
    expect(lkrAmount(2000),'2000.00');
    expect(lkrAmount('0.01'),'0.01');
    expect(()=>lkrAmount('12.345'),throwsFormatException);
  });
  test('billing month range is inclusive/exclusive up to twelve',(){
    expect(billingMonthAfter('2026-12-01',1),'2027-01-01');
    expect(validBillingRange('2026-01-01','2027-01-01'),isTrue);
    expect(validBillingRange('2026-01-01','2027-02-01'),isFalse);
    expect(validBillingRange('2026-12-01','2026-12-01'),isFalse);
  });
  test('summary covers full result rather than single returned item',(){
    final p=ObligationPage.fromJson(response());
    expect(p.items.length,1);
    expect(p.summary.count,2);
    expect(p.summary.generated,'4000.00');
    expect(p.summary.paid,'2000.00');
    expect(p.items.single.canCollect,isFalse);
  });
  test('paired cursors are required',(){
    final p=ObligationPage.fromJson(response(more:true));
    expect(p.nextDueDate,'2026-12-15');
    expect(p.nextId,'o1');
    final bad=response(more:true)..['next_cursor']={'after_id':'o1'};
    expect(()=>ObligationPage.fromJson(bad),throwsStateError);
  });
  test('reject provisional balances, never present as paid',(){
    expect(()=>ObligationPage.fromJson(response(basis:'GENERATED_OBLIGATIONS_ONLY')),
      throwsStateError);
  });
  test('unpaid obligation eligible for later cash flow but not collected here',(){
    expect(ObligationEntry.fromJson(entry('UNPAID')).canCollect,isTrue);
  });
  test('errors display safe authorized messages',(){
    expect(feeObligationError(PostgrestException(message:'denied',code:'42501')),
      contains('access denied'));
  });
}
