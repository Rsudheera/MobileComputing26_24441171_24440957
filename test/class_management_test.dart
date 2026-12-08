import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/classes/data/class_repository.dart';
import 'package:tuition_mobile_app/features/classes/presentation/class_screen.dart';

class FakeClasses implements ClassSource {
  final rows = <ClassRecord>[];
  @override
  Future<List<ClassRecord>> load(String instituteId) async => List.of(rows);
  @override
  Future<void> save(String instituteId, ClassDetails details, {String? classId}) async {
    rows.add(ClassRecord('1', details, false));
  }
  @override
  Future<void> archive(String instituteId, String classId) async {
    final row = rows.single;
    rows[0] = ClassRecord(row.id, row.details, true);
  }
}
void main() {
  test('class payload normalizes code and optional fields', () {
    const details = ClassDetails(name: ' Maths ', code: ' m1 ', subject: 'Maths');
    expect(details.toJson()['class_code'], 'M1');
    expect(details.toJson()['grade_level'], isNull);
  });
  testWidgets('staff cannot create or archive classes', (tester) async {
    final source = FakeClasses();
    await source.save('tenant', const ClassDetails(name: 'Maths', code: 'M1', subject: 'Maths'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ClassScreen(
      source: source, instituteId: 'tenant', canManage: false))));
    await tester.pumpAndSettle();
    expect(find.text('Maths'), findsOneWidget);
    expect(find.text('Create class'), findsNothing);
    expect(find.byTooltip('Archive class'), findsNothing);
  });
  testWidgets('owner form validates required fields', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ClassScreen(
      source: FakeClasses(), instituteId: 'tenant', canManage: true))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create class'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsNWidgets(3));
  });
}
