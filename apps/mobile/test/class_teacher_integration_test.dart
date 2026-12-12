import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_assignment_repository.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_repository.dart';
import 'package:tuition_mobile_app/features/teachers/presentation/teacher_assignment_section.dart';

class FakeAssignments implements ClassAssignmentSource {
  String? loadedClass;
  String? assignedTeacher;
  String? assignedClass;
  @override
  Future<List<TeacherAssignment>> load(String instituteId, String teacherId) async => [];
  @override
  Future<List<TeacherAssignment>> loadForClass(String instituteId, String classId) async {
    loadedClass = classId;
    return [];
  }
  @override
  Future<void> assign(String instituteId, String teacherId, String classId, String from, String? to) async {
    assignedTeacher = teacherId;
    assignedClass = classId;
  }
  @override
  Future<void> end(String instituteId, String assignmentId, String to) async {}
}

class FakeTeachers implements TeacherSource {
  @override
  Future<List<TeacherRecord>> load(String instituteId) async => [
    const TeacherRecord('t1', TeacherDetails(code: 'T1', name: 'Active Teacher'), true),
    const TeacherRecord('t2', TeacherDetails(code: 'T2', name: 'Archived Teacher'), false),
  ];
  @override
  Future<void> save(String instituteId, TeacherDetails details, {String? teacherId}) async {}
  @override
  Future<void> archive(String instituteId, String teacherId) async {}
}

void main() {
  testWidgets('class-side assignment uses selected teacher and fixed class', (tester) async {
    final source = FakeAssignments();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: TeacherAssignmentSection.forClass(source: source, teachers: FakeTeachers(),
        instituteId: 'i1', classId: 'c1', timezone: 'Asia/Colombo', canManage: true)))));
    await tester.pumpAndSettle();
    expect(source.loadedClass, 'c1');
    await tester.tap(find.text('Assign teacher'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('T2 · Archived Teacher'), findsNothing);
    await tester.tap(find.text('T1 · Active Teacher').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    expect(source.assignedTeacher, 't1');
    expect(source.assignedClass, 'c1');
  });
}
