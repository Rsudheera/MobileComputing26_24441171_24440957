import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/enrolments/data/class_roster_repository.dart';
import 'package:tuition_mobile_app/features/students/data/student_repository.dart';

void main(){
  test('class roster parses coverage independently of stored withdrawn status',(){
    final page=ClassRosterPage.fromJson({
      'class':{'id':'c','class_code':'M-1','name':'Math','archived':false},
      'as_of':'2027-01-05',
      'items':[{'enrolment_id':'e','student_id':'s','student_code':'S-01',
        'full_name':'Synthetic Learner','student_active':false,
        'start_date':'2027-01-01','end_date':'2027-01-10','status':'WITHDRAWN'}],
      'has_more':false,'next_after_code':null});
    expect(page.items.single.status,'WITHDRAWN');
    expect(page.items.single.studentActive,isFalse);
    expect(page.asOf,'2027-01-05');
  });
  test('roster keyset cursor is mandatory for additional pages',(){
    expect(()=>ClassRosterPage.fromJson({
      'class':{'class_code':'A','name':'Class','archived':false},
      'as_of':'2027-01-01','items':[],'has_more':true,
      'next_after_code':null}),throwsStateError);
  });
  test('student directory keeps current and upcoming counts distinct',(){
    final student=Student.fromJson({'id':'s','student_code':'S-1','full_name':'Synthetic Learner',
      'active':true,'current_class_count':2,'upcoming_class_count':1});
    expect(student.currentClassCount,2);
    expect(student.upcomingClassCount,1);
    expect(student.purposes,isNull);
  });
  test('permission error does not expose private information',(){
    expect(rosterError(PostgrestException(message:'denied',code:'42501')),
      contains('permission'));
  });
}
