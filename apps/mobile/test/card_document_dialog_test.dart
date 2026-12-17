import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/cards/data/card_document_repository.dart';
import 'package:tuition_mobile_app/features/cards/presentation/card_document_dialog.dart';

class FakeCardDocument implements CardDocumentSource{
  int recoveryCalls=0;
  @override Future<String> recoverToken(String institute,String card)async{
    recoveryCalls++;
    return 'a'*64;
  }
  @override Future<CardDocument> download(String institute,String card,
      {String format='pdf'})async=>CardDocument(
        Uint8List.fromList('%PDF-1.4'.codeUnits),'class-card-demo.pdf',format);
  @override Future<CardEmailStatus> emailStatus(String institute,String card)async=>
    const CardEmailStatus('NOT_CONFIGURED',0,true,false,false,null);
  @override Future<CardEmailStatus> requestEmail(String institute,String card,String id)async=>
    const CardEmailStatus('QUEUED',0,true,false,true,null);
  @override Future<String> authorizeWhatsApp(String institute,String card,String token,String id)async=>
    'AUTHORIZED';
}
void main(){
  testWidgets('QR requires explicit reveal and may be hidden',(tester)async{
    final source=FakeCardDocument();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:CardDocumentDialog(
      source:source,instituteId:'i',cardId:'c',
      canNotify:false,isCurrent:()=>true))));
    expect(source.recoveryCalls,0);
    expect(find.text('Reveal authorized QR'),findsOneWidget);
    await tester.tap(find.text('Reveal authorized QR'));
    await tester.pumpAndSettle();
    expect(source.recoveryCalls,1);
    expect(find.text('Hide QR now'),findsOneWidget);
    await tester.tap(find.text('Hide QR now'));
    await tester.pump();
    expect(find.text('Reveal authorized QR'),findsOneWidget);
  });
  testWidgets('notification actions hidden without permission',(tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:CardDocumentDialog(
      source:FakeCardDocument(),instituteId:'i',cardId:'c',
      canNotify:false,isCurrent:()=>true))));
    expect(find.text('Request simulated email'),findsNothing);
    expect(find.text('Authorize manual WhatsApp share'),findsNothing);
  });
}
