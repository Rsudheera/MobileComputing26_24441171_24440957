import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/payments/data/payment_history_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/payment_receipt_repository.dart';

Map<String,dynamic> transaction()=>{
  'id':'tx','receipt_number':'RCPT-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
  'student_id':'student','student_code':'S01','student_name':'Synthetic Student',
  'collected_by_membership_id':'collector','amount':3200,
  'currency':'LKR','method':'CASH','external_reference':null,
  'collected_at':'2026-12-16T10:00:00+00:00','recorded_at':'2026-12-16T10:00:01+00:00',
  'allocation_count':2,
};
Map<String,dynamic> history({bool more=false})=>{
  'currency':'LKR','timezone':'Asia/Colombo',
  'summary':{'transaction_count':4,'collected_total':6400},
  'items':[transaction()],'has_more':more,
  'next_cursor':more?{'after_collected_at':'2026-12-16T10:00:00+00:00','after_id':'tx'}:null,
};
Map<String,dynamic> details()=>{
  'timezone':'Asia/Colombo',
  'student':{'student_code':'S01','student_name':'Synthetic Student'},
  'transaction':transaction(),
  'allocations':[
    {'class_name':'Math','class_code':'C01','period_start':'2026-12-01','period_end':'2027-01-01','amount':'1200.00'},
    {'class_name':'Science','class_code':'C02','period_start':'2026-12-01','period_end':'2027-01-01','amount':'2000.00'},
  ],
};
void main(){
  test('collection date range is exclusive and bounded to 366 days',(){
    expect(validHistoryRange('2026-12-01','2027-01-01'),isTrue);
    expect(validHistoryRange('2026-12-01','2026-12-01'),isFalse);
    expect(validHistoryRange('2025-01-01','2026-01-02'),isTrue); // 366 days
    expect(validHistoryRange('2025-01-01','2026-01-03'),isFalse); // 367 days
    expect(validHistoryRange('2026-02-30','2026-03-01'),isFalse);
  });
  test('history totals are server-wide, not sum of first page',(){
    final page=PaymentHistoryPage.fromJson(history());
    expect(page.items.length,1);
    expect(page.count,4);
    expect(page.total,'6400.00');
  });
  test('history cursor requires both timestamp and ID',(){
    final page=PaymentHistoryPage.fromJson(history(more:true));
    expect(page.afterId,'tx');
    final bad=history(more:true)..['next_cursor']={'after_id':'tx'};
    expect(()=>PaymentHistoryPage.fromJson(bad),throwsStateError);
  });
  test('receipt itemized sums use integer cents and reject mismatch',(){
    final item=PaymentDetails.fromJson(details());
    expect(item.amount,'3200.00');
    expect(item.allocations.length,2);
    final bad=details();
    (bad['transaction'] as Map)['amount']=3201;
    expect(()=>PaymentDetails.fromJson(bad),throwsStateError);
  });
  test('PDF header and safe filenames are verified',(){
    validatePdfBytes(Uint8List.fromList('%PDF-1.4'.codeUnits));
    expect(()=>validatePdfBytes(Uint8List.fromList('{"error":"bad"}'.codeUnits)),
      throwsA(isA<ReceiptDocumentException>()));
    expect(safeReceiptFilename(
      'attachment; filename="RCPT-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA.pdf"','pdf'),
      'RCPT-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA.pdf');
    expect(safeReceiptFilename('attachment; filename="../bad.pdf"','pdf'),isNull);
  });
}
