import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/payments/data/payment_history_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/payment_receipt_repository.dart';
import 'package:tuition_mobile_app/features/payments/presentation/payment_history_screen.dart';

class FakeHistory implements PaymentHistorySource {
  final calls=<PaymentHistoryQuery>[];
  @override
  Future<PaymentHistoryPage> list(String institute,PaymentHistoryQuery query,
      {String? afterCollectedAt,String? afterId})async {
    calls.add(query);
    return const PaymentHistoryPage(items:[],count:0,total:'0.00',
      timezone:'Asia/Colombo',hasMore:false);
  }
  @override
  Future<PaymentDetails> details(String institute,String transactionId)async=>
    throw UnimplementedError();
}
class FakeReceipts implements PaymentReceiptSource {
  @override
  Future<ReceiptDownload> fetch(String institute,String transactionId,
      {String format='pdf'})async=>
    ReceiptDownload(Uint8List(0),'RCPT-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA.pdf','pdf');
}
void main(){
  testWidgets('payment history shows empty result and distinct collection totals',(tester)async{
    final source=FakeHistory();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:PaymentHistoryScreen(
      instituteId:'institute',timezone:'Asia/Colombo',
      source:source,receipts:FakeReceipts()))));
    await tester.pumpAndSettle();
    expect(find.text('Payment history'),findsOneWidget);
    expect(find.textContaining('0 transaction(s)'),findsOneWidget);
    expect(find.textContaining('No cash transactions'),findsOneWidget);
    expect(source.calls.length,1);
    expect(source.calls.single.studentId,isNull);
  });
}
