import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/enrolments/data/enrolment_repository.dart';

void main(){
  test('date-only serialization and exclusive cutoff validation',(){
    expect(dateOnly(DateTime(2027,1,5)),'2027-01-05');
    expect(validEnrolmentDates('2027-01-05',null,'2027-01-05'),isTrue);
    expect(validEnrolmentDates('2027-01-05','2027-01-06','2027-01-05'),isTrue);
    expect(validEnrolmentDates('2027-01-05','2027-01-05','2027-01-05'),isFalse);
    expect(validEnrolmentDates('2027-01-04',null,'2027-01-05'),isFalse);
  });
  test('history parses terminal status separately from current coverage',(){
    final page=EnrolmentPage.fromJson({'as_of':'2027-01-05','has_more':false,
      'next_cursor':null,'items':[{'id':'e1','class_id':'c1','class_code':'M-1',
        'class_name':'Math','class_archived':false,'start_date':'2027-01-01',
        'end_date':'2027-01-10','status':'WITHDRAWN','coverage':'CURRENT'}]});
    expect(page.items.single.status,'WITHDRAWN');
    expect(page.items.single.coverage,'CURRENT');
    expect(page.items.single.open,isFalse);
  });
  test('history requires both pagination cursor fields',(){
    expect(()=>EnrolmentPage.fromJson({'as_of':'2027-01-05','has_more':true,
      'items':[],'next_cursor':{'after_start_date':'2027-01-01'}}),throwsStateError);
  });
  test('overlap and permission errors have distinct messages',(){
    expect(enrolmentError(PostgrestException(message:'overlap',code:'23P01',
      details:'ENROLMENT_PERIOD_CONFLICT')),contains('overlapping'));
    expect(enrolmentError(PostgrestException(message:'denied',code:'42501')),
      contains('permission denied'));
  });
}
