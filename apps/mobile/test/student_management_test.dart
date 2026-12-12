import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/students/data/student_repository.dart';
void main(){
  test('directory interprets null recipient summary as unauthorized',(){
    final s=Student.fromJson({'id':'s','student_code':'S-1','full_name':'Synthetic Student',
      'active':true,'active_guardian_count':1,'primary_guardian':{'name':'Parent'},
      'duplicate_warning':{'possible_duplicate':true}});
    expect(s.purposes,isNull);
    expect(s.duplicate,isTrue);
    expect(s.guardianCount,1);
  });
  test('directory cursor and page parsing',(){
    final page=StudentPage.fromJson({'items':<Map<String,dynamic>>[],
      'has_more':true,'next_after_code':'S-05'});
    expect(page.more,isTrue);
    expect(page.next,'S-05');
  });
  test('phone formats and optional student phone',(){
    expect(validPhone(''),isTrue);
    expect(validPhone('',required:true),isFalse);
    expect(validPhone('071 234 5678',required:true),isTrue);
    expect(validPhone('+94712345678'),isTrue);
    expect(validPhone('123'),isFalse);
  });
  test('registration always explicitly supplies guardian and no recipient defaults',(){
    const g=GuardianDetails('Synthetic Parent','0771234567','','Parent');
    expect(g.toJson()['is_primary'],isTrue);
    expect((g.toJson()['guardian'] as Map)['phone'],'0771234567');
    const student=StudentDetails(' s-1 ','Synthetic Student','','');
    expect(student.toJson()['student_code'],'S-1');
    expect(student.toJson()['phone'],isNull);
  });
}
