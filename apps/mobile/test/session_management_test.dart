import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/classes/data/session_repository.dart';
void main(){
  test('generation uses exclusive end and 90 calendar day limit',(){
    final today=DateTime(2027,1,1);
    expect(validGenerationRange(today,DateTime(2027,4,1),today),isTrue);
    expect(validGenerationRange(today,DateTime(2027,4,2),today),isFalse);
    expect(validGenerationRange(today,today,today),isFalse);
    expect(validGenerationRange(DateTime(2026,12,31),today,today),isFalse);
  });
  test('only future scheduled unfinalised sessions are editable',(){
    final row=<String,dynamic>{'id':'a','status':'SCHEDULED','venue_name':'Hall A','starts_at':'2027-01-02T09:00:00Z','ends_at':'2027-01-02T11:00:00Z'};
    expect(ClassSession(row).editable(DateTime.utc(2027,1,1)),isTrue);
    expect(ClassSession(row).editable(DateTime.utc(2027,1,2,9)),isFalse);
    expect(ClassSession({...row,'status':'CANCELLED'}).editable(DateTime.utc(2027,1,1)),isFalse);
  });
}
