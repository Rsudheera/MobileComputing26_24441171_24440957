import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_intent_store.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_attendance_register_repository.dart';
import 'package:tuition_mobile_app/features/attendance/presentation/attendance_correction_screen.dart';

class FakeCorrectionStore implements AttendanceCorrectionIntentStore {
  CorrectionIntent? pending;
  int writes = 0, clears = 0;
  @override
  Future<CorrectionIntent?> read(String account, String institute,
      String classId, String sessionId, String attendance) async => pending;
  @override
  Future<void> write(CorrectionIntent intent) async {
    pending = intent;
    writes++;
  }
  @override
  Future<void> clear(String account, String institute,
      String classId, String sessionId, String attendance) async {
    pending = null;
    clears++;
  }
}

class FakeCorrections implements AttendanceCorrectionSource {
  int corrections = 0, historyReads = 0;
  CorrectionIntent? last;
  @override
  Future<AttendanceCorrectionOutcome> correct(CorrectionIntent intent) async {
    corrections++;
    last = intent;
    return AttendanceCorrectionOutcome(
      status: 'CORRECTED', created: true,
      correction: AttendanceCorrection(
        id: 'correction', attendanceId: intent.attendanceId,
        version: intent.expectedVersion + 1,
        fromStatus: 'PRESENT', toStatus: 'ABSENT',
        reason: intent.reason, actorId: 'staff',
        correctedAt: '2026-12-21T11:00:00Z'),
    );
  }

  @override
  Future<AttendanceCorrectionHistory> history(
      String institute, String classId, String sessionId, String attendance, {
      int? beforeVersion, int pageSize = 50}) async {
    historyReads++;
    return const AttendanceCorrectionHistory(items: [], hasMore: false);
  }
}

Widget app(FakeCorrections source, FakeCorrectionStore store) => MaterialApp(
  home: AttendanceCorrectionScreen(
    source: source, intentStore: store,
    instituteId: 'i', classId: 'c', sessionId: 's',
    accountId: 'user', classLabel: 'Mathematics',
    sessionLabel: '2026-12-21 · Completed',
    student: const RegisterStudent(
      id: 'student', code: 'S01', name: 'Synthetic Student',
      status: 'PRESENT', paymentStatus: 'PAID',
      active: true, dateEligible: true, coverageIncludesDate: true,
      attendanceId: 'att', method: 'QR_SCAN',
      recordedAt: '2026-12-21T08:00:00Z'),
  ),
);

void main() {
  testWidgets('correction requires reason, review and final dialog',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeCorrections();
    final store = FakeCorrectionStore();
    await tester.pumpWidget(app(source, store));
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('submit-correction'));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('correction-reason')), 'Attendance was incorrect');
    await tester.ensureVisible(find.byKey(const ValueKey('correction-reviewed')));
    await tester.tap(find.byKey(const ValueKey('correction-reviewed')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);

    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(source.corrections, 0);
    expect(store.writes, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm correction'));
    await tester.pumpAndSettle();
    expect(source.corrections, 1);
    expect(source.last!.correctedStatus, 'ABSENT');
    expect(source.last!.expectedVersion, 0);
    expect(store.writes, 1);
    expect(store.clears, 1);
    expect(find.textContaining('saved and audited'), findsOneWidget);
  });

  testWidgets('pending request blocks new correction and offers exact retry',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeCorrections();
    final store = FakeCorrectionStore()
      ..pending = const CorrectionIntent(
        requestId: 'd101d2e4-38c0-46b3-85d6-b593e8cadf21',
        accountId: 'user', instituteId: 'i', classId: 'c',
        sessionId: 's', attendanceId: 'att',
        expectedVersion: 0, correctedStatus: 'ABSENT',
        reason: 'Wrong recorded status');
    await tester.pumpWidget(app(source, store));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('submit-correction')), findsNothing);
    final retry = find.byKey(const ValueKey('retry-correction'));
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(source.corrections, 1);
    expect(source.last!.requestId, 'd101d2e4-38c0-46b3-85d6-b593e8cadf21');
    expect(store.writes, 0);
    expect(store.clears, 1);
  });
}
