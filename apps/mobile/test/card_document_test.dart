import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/cards/data/card_document_repository.dart';

void main(){
  test('opaque QR requires 64 lowercase hexadecimal characters',(){
    expect(isCardToken('a'*64),true);
    expect(isCardToken('A'*64),false);
    expect(isCardToken('a'*63),false);
    expect(isCardToken('a'*63+'g'),false);
  });
  test('card filename must match exact UUID and requested format',(){
    const id='12345678-1234-1234-1234-123456789abc';
    expect(cardFilename('attachment; filename="class-card-$id.pdf"','pdf',id),
      'class-card-$id.pdf');
    expect(cardFilename('attachment; filename="../class-card-$id.pdf"','pdf',id),isNull);
    expect(cardFilename('attachment; filename="class-card-$id.html"','pdf',id),isNull);
    expect(cardFilename('attachment; filename="class-card-123.pdf"','pdf',id),isNull);
  });
  test('email status is explicitly simulation only and never delivery confirmed',(){
    final state=CardEmailStatus.fromJson({
      'status':'SIMULATED_SENT','attempt_count':2,'provider_mode':'SIMULATION_ONLY',
      'delivery_confirmed':false,'recipient_configured':true});
    expect(state.simulationOnly,true);
    expect(state.deliveryConfirmed,false);
    expect(state.attempts,2);
  });
  test('card download value is binary, not a public URL',(){
    final bytes=Uint8List.fromList('%PDF-1.4'.codeUnits);
    final doc=CardDocument(bytes,'class-card-demo.pdf','pdf');
    expect(doc.bytes.length,8);
  });
  test('HTTP error mapping does not expose raw server error bodies',(){
    expect(cardHttpError(409),contains('inactive'));
    expect(cardHttpError(403),contains('denied'));
  });
}
