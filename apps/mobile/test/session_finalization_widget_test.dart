import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_finalization_repository.dart';
import 'package:tuition_mobile_app/features/attendance/presentation/session_finalization_screen.dart';

class FakeFinalizationSource implements SessionFinalizationSource {
  int previews = 0, writes = 0;
  bool changed = false;
  String? receivedToken;
  bool? receivedHeld;
  @override
  Future<FinalizationResult> preview(
      String institute, String classId, String sessionId) async {
    previews++;
    return FinalizationResult(
      status: 'PREVIEW', finalized: false, created: false,
      previewToken: 'a' * 64, sessionDate: '2026-12-20',
      startsAt: '2026-12-20T08:00:00Z',
      endsAt: '2026-12-20T10:00:00Z',
      counts: const FinalizationCounts(
        roster: 2, present: 1, notMarked: 1, absent: 0),
      roster: const [
        FinalizationStudent(studentId: 'one', enrolmentId: 'e1',
          code: 'S001', name: 'One', status: 'PRESENT',
          attendanceId: 'attendance-1'),
        FinalizationStudent(studentId: 'two', enrolmentId: 'e2',
          code: 'S002', name: 'Two', status: 'NOT_MARKED'),
      ],
    );
  }
  @override
  Future<FinalizationResult> finalize(
      String institute, String classId, String sessionId,
      String previewToken, {required bool heldConfirmed}) async {
    writes++;
    receivedToken = previewToken;
    receivedHeld = heldConfirmed;
    if (changed) {
      return const FinalizationResult(
        status: 'PREVIEW_CHANGED', finalized: false, created: false);
    }
    return const FinalizationResult(
      status: 'FINALIZED', finalized: true, created: true,
      finalizationId: 'closure', finalisedAt: '2026-12-20T11:00:00Z',
      finalisedBy: 'staff',
      counts: FinalizationCounts(
        roster: 2, present: 1, notMarked: 0, absent: 1),
    );
  }
}

Widget testApp(FakeFinalizationSource source) => MaterialApp(
  home: SessionFinalizationScreen(
    source: source, instituteId: 'i', classId: 'c', sessionId: 's',
    classLabel: 'Maths', sessionLabel: '2026-12-20 10:00',
    accountId: 'account',
  ),
);

void main() {
  testWidgets('cannot finalize until both review acknowledgments and dialog',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeFinalizationSource();
    await tester.pumpWidget(testApp(source));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not marked → Absent'), findsOneWidget);
    final button = find.byKey(const ValueKey('finalize-session-button'));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(source.writes, 0);

    await tester.ensureVisible(find.byKey(const ValueKey('reviewed-finalization-roster')));
    await tester.tap(find.byKey(const ValueKey('reviewed-finalization-roster')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('held-session-confirmed')));
    await tester.tap(find.byKey(const ValueKey('held-session-confirmed')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);

    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(source.writes, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Finalize session'));
    await tester.pumpAndSettle();
    expect(source.writes, 1);
    expect(source.receivedHeld, true);
    expect(source.receivedToken, 'a' * 64);
    expect(find.text('Finalization confirmed'), findsOneWidget);
  });

  testWidgets('PREVIEW_CHANGED blocks replay until fresh review', (tester) async {
    tester.view.physicalSize = const Size(1200, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeFinalizationSource()..changed = true;
    await tester.pumpWidget(testApp(source));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reviewed-finalization-roster')));
    await tester.tap(find.byKey(const ValueKey('held-session-confirmed')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('finalize-session-button')));
    await tester.tap(find.byKey(const ValueKey('finalize-session-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finalize session'));
    await tester.pumpAndSettle();
    expect(source.writes, 1);
    expect(find.textContaining('Roster or session changed'), findsOneWidget);
    expect(find.byKey(const ValueKey('finalize-session-button')), findsNothing);
    await tester.tap(find.text('Refresh finalization preview'));
    await tester.pumpAndSettle();
    expect(source.previews, 2);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('finalize-session-button'))).onPressed, isNull);
  });
}
