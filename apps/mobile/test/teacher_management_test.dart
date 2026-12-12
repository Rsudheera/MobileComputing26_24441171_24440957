import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_repository.dart';
import 'package:tuition_mobile_app/features/teachers/presentation/teacher_screen.dart';

class FakeTeachers implements TeacherSource {
  final records = <TeacherRecord>[];
  @override
  Future<List<TeacherRecord>> load(String instituteId) async => List.of(records);
  @override
  Future<void> save(String instituteId, TeacherDetails details, {String? teacherId}) async {
    records.add(TeacherRecord('1', details, true));
  }
  @override
  Future<void> archive(String instituteId, String teacherId) async {
    final record = records.single;
    records[0] = TeacherRecord(record.id, record.details, false);
  }
}

void main() {
  test('payload and filters', () {
    const details = TeacherDetails(code: ' t-1 ', name: ' Test ', subjects: ['Maths']);
    expect(details.toJson()['teacher_code'], 'T-1');
    expect(details.toJson()['phone'], isNull);
    expect(teacherMatches(const TeacherRecord('1', details, true), 'maths', 'Active'), isTrue);
    expect(teacherMatches(const TeacherRecord('1', details, false), 'maths', 'Active'), isFalse);
    expect(validTeacherPhone('077 123 4567'), isTrue);
    expect(validTeacherPhone('+94771234567'), isTrue);
    expect(validTeacherPhone('123'), isFalse);
  });

  testWidgets('create and view teacher', (tester) async {
    final source = FakeTeachers();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeacherScreen(
      source: source, instituteId: 'test', onBack: () {}))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add teacher'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'T-1');
    await tester.enterText(find.byType(TextFormField).at(1), 'Test Teacher');
    await tester.ensureVisible(find.text('Save teacher'));
    await tester.tap(find.text('Save teacher'));
    await tester.pumpAndSettle();
    expect(source.records.length, 1);
    expect(find.text('Test Teacher'), findsOneWidget);
    await tester.tap(find.text('Test Teacher'));
    await tester.pumpAndSettle();
    expect(find.text('Archive teacher'), findsOneWidget);
  });
}
