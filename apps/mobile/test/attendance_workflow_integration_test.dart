import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/attendance/data/manual_attendance_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_attendance_register_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_finalization_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_intent_store.dart';
import 'package:tuition_mobile_app/features/attendance/presentation/session_attendance_register_screen.dart';

/// Deterministic in-memory fake of the *server contract*. No hosted writes.
/// A single state is shared by register, manual check-in, finalization and
/// correction so these tests exercise actual mobile navigation/reconciliation.
class AttendanceScenario implements SessionAttendanceRegisterSource,
    ManualAttendanceSource, SessionFinalizationSource,
    AttendanceCorrectionSource, AttendanceCorrectionIntentStore {
  bool finalized = false;
  bool conflictOnFinalization = false;
  int registerReads = 0, manualWrites = 0, finalizationWrites = 0,
      correctionWrites = 0, storedWrites = 0;
  CorrectionIntent? pending;
  final statuses = <String, String>{
    'student1': 'NOT_MARKED', 'student2': 'NOT_MARKED',
  };
  final original = <String, String>{};
  final methods = <String, String>{};
  final versions = <String, int>{};
  final corrections = <String, List<AttendanceCorrection>>{};

  RegisterStudent _student(String id) {
    final status = statuses[id]!;
    return RegisterStudent(
      id: id, code: id == 'student1' ? 'S001' : 'S002',
      name: id == 'student1' ? 'Synthetic One' : 'Synthetic Two',
      status: status, originalStatus: original[id],
      paymentStatus: 'PAID', active: true, dateEligible: true,
      coverageIncludesDate: true,
      attendanceId: status == 'NOT_MARKED' ? null : 'attendance-$id',
      method: methods[id], correctionVersion: versions[id] ?? 0,
      recordedAt: status == 'NOT_MARKED' ? null : '2026-12-21T09:00:00Z',
    );
  }

  @override
  Future<SessionAttendancePage> load(
      String institute, String classId, String sessionId, {
      String? search, RegisterCursor? cursor, int pageSize = 50}) async {
    registerReads++;
    final selected = statuses.keys.where((id) =>
      search == null || search.isEmpty ||
      _student(id).code.toLowerCase().contains(search.toLowerCase()) ||
      _student(id).name.toLowerCase().contains(search.toLowerCase()))
      .map(_student).toList();
    return SessionAttendancePage(
      available: true, windowOpen: !finalized, finalised: finalized,
      sessionStatus: finalized ? 'COMPLETED' : 'SCHEDULED',
      sessionDate: '2026-12-21',
      summary: RegisterSummary(
        2, 2,
        statuses.values.where((x) => x == 'PRESENT').length,
        statuses.values.where((x) => x == 'NOT_MARKED').length,
        statuses.values.where((x) => x == 'ABSENT').length),
      matchedCount: selected.length, students: selected,
      hasMore: false,
    );
  }

  @override
  Future<ManualAttendanceResult> record(
      String institute, String classId, String sessionId,
      String studentId, String reason) async {
    manualWrites++;
    if (finalized) {
      return const ManualAttendanceResult(
        status: 'SESSION_NOT_OPEN', recorded: false, created: false);
    }
    if (statuses[studentId] == 'PRESENT') {
      return const ManualAttendanceResult(
        status: 'ALREADY_MARKED', recorded: true, created: false);
    }
    statuses[studentId] = 'PRESENT';
    original[studentId] = 'PRESENT';
    methods[studentId] = 'MANUAL_ROSTER';
    return const ManualAttendanceResult(
      status: 'RECORDED', recorded: true, created: true,
      studentCode: 'S001', studentName: 'Synthetic One');
  }

  @override
  Future<FinalizationResult> preview(
      String institute, String classId, String sessionId) async {
    if (finalized) {
      return FinalizationResult(
        status: 'ALREADY_FINALIZED', finalized: true, created: false,
        finalizationId: 'closure', finalisedAt: '2026-12-21T10:00:00Z',
        finalisedBy: 'staff',
        counts: FinalizationCounts(
          roster: 2, present: original.values.where((x) => x == 'PRESENT').length,
          notMarked: 0,
          absent: original.values.where((x) => x == 'ABSENT').length),
      );
    }
    final previewStudents = statuses.keys.map((id) =>
      FinalizationStudent(
        studentId: id, enrolmentId: 'enrol-$id',
        code: _student(id).code, name: _student(id).name,
        status: statuses[id]!,
        attendanceId: statuses[id] == 'NOT_MARKED'
          ? null : 'attendance-$id')).toList();
    return FinalizationResult(
      status: 'PREVIEW', finalized: false, created: false,
      previewToken: 'a' * 64, sessionDate: '2026-12-21',
      startsAt: '2026-12-21T08:00:00Z',
      endsAt: '2026-12-21T09:00:00Z',
      roster: previewStudents,
      counts: FinalizationCounts(
        roster: 2,
        present: statuses.values.where((x) => x == 'PRESENT').length,
        notMarked: statuses.values.where((x) => x == 'NOT_MARKED').length,
        absent: 0),
    );
  }

  @override
  Future<FinalizationResult> finalize(
      String institute, String classId, String sessionId,
      String token, {required bool heldConfirmed}) async {
    finalizationWrites++;
    if (conflictOnFinalization) {
      return const FinalizationResult(
        status: 'PREVIEW_CHANGED', finalized: false, created: false);
    }
    if (!heldConfirmed || token != 'a' * 64) {
      throw StateError('Invalid confirmation');
    }
    finalized = true;
    for (final id in statuses.keys) {
      if (statuses[id] == 'NOT_MARKED') {
        statuses[id] = 'ABSENT';
        original[id] = 'ABSENT';
        methods[id] = 'FINALIZATION';
      }
    }
    return FinalizationResult(
      status: 'FINALIZED', finalized: true, created: true,
      finalizationId: 'closure', finalisedAt: '2026-12-21T10:00:00Z',
      finalisedBy: 'staff',
      counts: FinalizationCounts(
        roster: 2,
        present: statuses.values.where((x) => x == 'PRESENT').length,
        notMarked: 0,
        absent: statuses.values.where((x) => x == 'ABSENT').length),
    );
  }

  @override
  Future<AttendanceCorrectionOutcome> correct(CorrectionIntent intent) async {
    correctionWrites++;
    final id = intent.attendanceId.replaceFirst('attendance-', '');
    final current = statuses[id]!;
    if (versions[id] != null && versions[id] != intent.expectedVersion ||
        versions[id] == null && intent.expectedVersion != 0) {
      return AttendanceCorrectionOutcome(
        status: 'VERSION_CHANGED', created: false,
        currentVersion: versions[id] ?? 0, currentStatus: current);
    }
    final version = intent.expectedVersion + 1;
    final event = AttendanceCorrection(
      id: 'correction-$version', attendanceId: intent.attendanceId,
      version: version, fromStatus: current,
      toStatus: intent.correctedStatus, reason: intent.reason,
      actorId: 'staff', correctedAt: '2026-12-21T11:00:00Z');
    corrections.putIfAbsent(id, () => []).insert(0, event);
    versions[id] = version;
    statuses[id] = intent.correctedStatus;
    return AttendanceCorrectionOutcome(
      status: 'CORRECTED', created: true, correction: event);
  }

  @override
  Future<AttendanceCorrectionHistory> history(
      String institute, String classId, String sessionId,
      String attendanceId, {int? beforeVersion, int pageSize = 50}) async {
    final id = attendanceId.replaceFirst('attendance-', '');
    final items = corrections[id] ?? [];
    final filtered = items.where((x) =>
      beforeVersion == null || x.version < beforeVersion).toList();
    return AttendanceCorrectionHistory(items: filtered, hasMore: false);
  }

  @override
  Future<CorrectionIntent?> read(String account, String institute,
      String classId, String sessionId, String attendanceId) async => pending;
  @override
  Future<void> write(CorrectionIntent intent) async {
    storedWrites++;
    pending = intent;
  }
  @override
  Future<void> clear(String account, String institute,
      String classId, String sessionId, String attendanceId) async {
    pending = null;
  }
}

Widget app(AttendanceScenario fake) => MaterialApp(
  home: SessionAttendanceRegisterScreen(
    source: fake, manualSource: fake, finalizationSource: fake,
    correctionSource: fake, correctionStore: fake,
    instituteId: 'institute', classId: 'class', sessionId: 'session',
    classLabel: 'Synthetic Maths', sessionLabel: '2026-12-21',
    accountId: 'account',
  ),
);

void wide(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('manual check-in -> register -> reviewed finalization -> absences',
      (tester) async {
    wide(tester);
    final fake = AttendanceScenario();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();

    expect(find.textContaining('Not marked: 2'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('manual-mark-student1')));
    await tester.tap(find.byKey(const ValueKey('manual-mark-student1')));
    await tester.pumpAndSettle();
    expect(fake.manualWrites, 0);
    await tester.tap(find.byKey(const ValueKey('manual-reason')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Card not issued').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Record Present'));
    await tester.pumpAndSettle();
    expect(fake.manualWrites, 1);
    expect(fake.statuses['student1'], 'PRESENT');
    expect(find.textContaining('Present: 1'), findsOneWidget);
    expect(fake.registerReads, greaterThanOrEqualTo(2));

    await tester.ensureVisible(find.byKey(
      const ValueKey('open-finalization-review')));
    await tester.tap(find.byKey(
      const ValueKey('open-finalization-review')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Will become Absent: 1'), findsOneWidget);
    expect(fake.finalizationWrites, 0);
    await tester.ensureVisible(find.byKey(
      const ValueKey('reviewed-finalization-roster')));
    await tester.tap(find.byKey(
      const ValueKey('reviewed-finalization-roster')));
    await tester.ensureVisible(find.byKey(
      const ValueKey('held-session-confirmed')));
    await tester.tap(find.byKey(
      const ValueKey('held-session-confirmed')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(
      const ValueKey('finalize-session-button')));
    await tester.tap(find.byKey(
      const ValueKey('finalize-session-button')));
    await tester.pumpAndSettle();
    expect(fake.finalizationWrites, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Finalize session'));
    await tester.pumpAndSettle();
    expect(fake.finalizationWrites, 1);
    expect(fake.statuses['student1'], 'PRESENT');
    expect(fake.statuses['student2'], 'ABSENT');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Absent: 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('manual-mark-student2')), findsNothing);
  });

  testWidgets('finalized absence -> audited correction -> refreshed register',
      (tester) async {
    wide(tester);
    final fake = AttendanceScenario()
      ..finalized = true
      ..statuses['student1'] = 'PRESENT'
      ..statuses['student2'] = 'ABSENT'
      ..original['student1'] = 'PRESENT'
      ..original['student2'] = 'ABSENT'
      ..methods['student1'] = 'QR_SCAN'
      ..methods['student2'] = 'FINALIZATION';
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(
      const ValueKey('correction-open-student2')));
    await tester.tap(find.byKey(
      const ValueKey('correction-open-student2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Original method: FINALIZATION'),
      findsOneWidget);
    expect(fake.correctionWrites, 0);

    await tester.enterText(
      find.byKey(const ValueKey('correction-reason')),
      'Attendance verified after closure');
    await tester.ensureVisible(find.byKey(
      const ValueKey('correction-reviewed')));
    await tester.tap(find.byKey(
      const ValueKey('correction-reviewed')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(
      const ValueKey('submit-correction')));
    await tester.tap(find.byKey(
      const ValueKey('submit-correction')));
    await tester.pumpAndSettle();
    expect(fake.correctionWrites, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm correction'));
    await tester.pumpAndSettle();
    expect(fake.correctionWrites, 1);
    expect(fake.storedWrites, 1);
    expect(fake.pending, isNull);
    expect(fake.statuses['student2'], 'PRESENT');
    expect(fake.original['student2'], 'ABSENT');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Present: 2'), findsOneWidget);
    expect(find.textContaining('Corrected · Version 1'), findsOneWidget);
  });
}
