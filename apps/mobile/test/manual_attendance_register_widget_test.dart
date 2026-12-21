import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/manual_attendance_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_attendance_register_repository.dart';
import 'package:tuition_mobile_app/features/attendance/presentation/session_attendance_register_screen.dart';

class FakeRegister implements SessionAttendanceRegisterSource {
  FakeRegister({this.paid = true});
  final bool paid;
  int reads = 0;
  @override
  Future<SessionAttendancePage> load(String institute, String classId,
    String sessionId, {String? search, RegisterCursor? cursor,
    int pageSize = 50}) async {
    reads++;
    return SessionAttendancePage(
      available: true, windowOpen: true, finalised: false,
      sessionStatus: 'SCHEDULED', sessionDate: '2026-12-21',
      summary: const RegisterSummary(1, 1, 0, 1, 0),
      matchedCount: 1, hasMore: false,
      students: [
        RegisterStudent(id: 's1', code: 'ST001', name: 'Synthetic Student',
          status: 'NOT_MARKED', paymentStatus: paid ? 'PAID' : 'UNPAID',
          active: true, dateEligible: true, coverageIncludesDate: true),
      ],
    );
  }
}
class FakeManual implements ManualAttendanceSource {
  int calls = 0;
  String? lastReason;
  @override
  Future<ManualAttendanceResult> record(String institute, String classId,
      String sessionId, String studentId, String reason) async {
    calls++;
    lastReason = reason;
    return const ManualAttendanceResult(
      status: 'RECORDED', recorded: true, created: true,
      studentCode: 'ST001', studentName: 'Synthetic Student',
      method: 'MANUAL_ROSTER', studentId: 's1');
  }
}
Widget app(FakeRegister source, FakeManual manual) => MaterialApp(
  home: SessionAttendanceRegisterScreen(
    source: source, manualSource: manual,
    instituteId: 'i', classId: 'c', sessionId: 'session',
    classLabel: 'Maths', sessionLabel: '2026-12-21',
    accountId: 'user-1',
  ),
);

void main() {
  testWidgets('manual flow requires reason and explicit confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final register = FakeRegister();
    final manual = FakeManual();
    await tester.pumpWidget(app(register, manual));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('manual-mark-s1')));
    await tester.pumpAndSettle();
    expect(find.text('Confirm manual Present'), findsOneWidget);
    expect(manual.calls, 0);
    final submit = find.widgetWithText(FilledButton, 'Record Present');
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('manual-reason')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Card unreadable').last);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(manual.calls, 1);
    expect(manual.lastReason, 'CARD_UNREADABLE');
    expect(find.textContaining('Present recorded manually'), findsOneWidget);
    expect(register.reads, greaterThanOrEqualTo(2));
  });

  testWidgets('unpaid roster student cannot be manually marked',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final manual = FakeManual();
    await tester.pumpWidget(app(FakeRegister(paid: false), manual));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('manual-mark-s1')), findsNothing);
    expect(manual.calls, 0);
  });
}
