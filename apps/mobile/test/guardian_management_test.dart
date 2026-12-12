import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/students/data/guardian_repository.dart';
void main() {
  test('guardian and link parse active, primary and inactive historical fields',(){
    final g=Guardian.fromJson({'id':'g1','full_name':'Synthetic Guardian',
      'phone_e164':'+94771234567','email':null,'active':true});
    expect(g.name,'Synthetic Guardian');
    expect(g.phone,'+94771234567');
    expect(g.email,'');
    final link=GuardianLink.fromJson({'guardian_id':'g1','active':false,
      'is_primary':false,'relationship_label':'Parent'});
    expect(link.active,isFalse);
    expect(link.relationship,'Parent');
  });
  test('full replacement retains blank optional contact as null',(){
    const details=GuardianDetail('Synthetic Parent','','');
    expect(details.toJson()['phone'],isNull);
    expect(details.toJson()['email'],isNull);
    expect(validateGuardian(details),isNull);
    expect(validateGuardian(const GuardianDetail('','', '')),isNotNull);
    expect(validateRelationship(List.filled(101, 'A').join()),isNotNull);
  });
  test('permission and primary uniqueness failures get actionable messages',(){
    expect(guardianError(PostgrestException(message:'denied',code:'42501')),contains('denied'));
    expect(guardianError(PostgrestException(message:'duplicate',code:'23505')),contains('primary'));
    expect(guardianError(PostgrestException(message:'blocked',code:'22023')),contains('recipient'));
  });
}
