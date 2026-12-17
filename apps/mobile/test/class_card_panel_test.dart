import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/cards/data/class_card_repository.dart';
import 'package:tuition_mobile_app/features/cards/presentation/class_card_panel.dart';

class FakeCards implements ClassCardSource{
  int readCount=0,issueCount=0;
  final List<ClassCard> cards=[];
  @override
  Future<CardHistoryPage> history(String institute,String obligation,{int? beforeVersion})async{
    readCount++;
    return CardHistoryPage(List.of(cards),false,null);
  }
  @override
  Future<CardActionResult> issue(String institute,String obligation)async{
    issueCount++;
    const card=ClassCard(id:'c1',obligationId:'o1',
      version:1,status:'ACTIVE',issuedAt:'2026-12-17T06:00:00Z');
    cards.add(card);
    return const CardActionResult('CREATED',card,'Synthetic Student','S01',
      'Math',['Synthetic Teacher'],'2026-12-17','2026-12-01','2027-01-01',true);
  }
  @override
  Future<CardActionResult> change(String institute,String cardId,String operation,String reason)async{
    throw UnimplementedError();
  }
}
void main(){
  testWidgets('card management reads history before offering issue',(tester)async{
    final source=FakeCards();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(
      child:ClassCardPanel(source:source,instituteId:'i1',obligationId:'o1',
        studentLabel:'Synthetic Student',classLabel:'Math')))));
    await tester.pumpAndSettle();
    expect(source.readCount,1);
    expect(find.text('Issue eligible card'),findsOneWidget);
    await tester.tap(find.text('Issue eligible card'));
    await tester.pumpAndSettle();
    expect(source.issueCount,0);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(source.issueCount,1);
    expect(find.textContaining('Card v1'),findsOneWidget);
    expect(find.text('Issue eligible card'),findsNothing);
  });
}
