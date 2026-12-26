import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/classes/data/class_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/monthly_billing_intent_store.dart';
import 'package:tuition_mobile_app/features/payments/data/monthly_billing_repository.dart';
import 'package:tuition_mobile_app/features/payments/presentation/monthly_billing_screen.dart';

class FakeClasses implements ClassSource {
  @override
  Future<List<ClassRecord>> load(String institute) async => [
    const ClassRecord('class-1', ClassDetails(
      name: 'Synthetic Mathematics', code: 'M10',
      subject: 'Mathematics'), false),
  ];
  @override
  Future<void> save(String institute, ClassDetails details,
      {String? classId}) async {}
  @override
  Future<void> archive(String institute, String classId) async {}
}

class FakeStore implements MonthlyBillingIntentStore {
  BillingBatchIntent? saved;
  int writes = 0, clears = 0;
  @override
  Future<BillingBatchIntent?> read(
      String account, String institute, String membership) async => saved;
  @override
  Future<void> write(BillingBatchIntent intent) async {
    writes++;
    saved = intent;
  }
  @override
  Future<void> clear(
      String account, String institute, String membership) async {
    clears++;
    saved = null;
  }
}

class FakeBilling implements MonthlyBillingSource {
  int previews = 0, writes = 0;
  bool blocked = false, offline = false;
  BillingBatchIntent? lastIntent;

  @override
  Future<MonthlyBillingPreview> preview(
      String institute, List<String> classes, String month) async {
    previews++;
    final items = <Map<String, dynamic>>[
      {
        'class_id': 'class-1', 'student_id': 'student-1',
        'status': 'READY',
        'preview': {
          'status': 'PREVIEW', 'binding': false,
          'class_id': 'class-1', 'student_id': 'student-1',
          'scheduled_days': 4, 'eligible_days': 4,
          'scheduled_dates': ['$month session days'],
          'amount': 2000,
        },
      },
      if (blocked) {
        'class_id': 'class-1', 'student_id': 'student-2',
        'status': 'BLOCKED', 'reason': 'NO_SCHEDULE',
      },
    ];
    return MonthlyBillingPreview.parse({
      'status': 'PREVIEW', 'binding': false, 'currency': 'LKR',
      'month_start': month, 'class_ids': ['class-1'],
      'ready_count': 1, 'existing_count': 0,
      'skipped_count': 0, 'blocked_count': blocked ? 1 : 0,
      'new_total': 2000, 'items': items,
    }, instituteId: institute,
      selectedClassIds: classes, month: month);
  }

  @override
  Future<BillingBatchResult> generate(BillingBatchIntent intent) async {
    writes++;
    lastIntent = intent;
    if (offline) throw StateError('offline');
    return BillingBatchResult.parse({
      'status': 'COMPLETED', 'request_id': intent.requestId,
      'currency': 'LKR', 'created_count': 1,
      'existing_count': 0, 'skipped_count': 0,
      'items': [{
        'class_id': 'class-1', 'student_id': 'student-1',
        'status': 'CREATED', 'obligation_id': 'obligation-1',
        'amount': 2000,
      }],
    }, intent);
  }
}

Widget app(FakeBilling fake, FakeStore store) => MaterialApp(
  home: Scaffold(body: MonthlyBillingScreen(
    source: fake, classes: FakeClasses(), store: store,
    accountId: 'user', instituteId: 'institute',
    membershipId: 'owner', timezone: 'Asia/Colombo',
    onCommitted: () {},
  )),
);

void wide(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 1500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> reveal(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(
    finder, 250, scrollable: find.byType(Scrollable).first,
    maxScrolls: 25);
  await tester.ensureVisible(finder);
}

void main() {
  testWidgets('preview is read-only; explicit confirmation saves and refreshes',
      (tester) async {
    wide(tester);
    final fake = FakeBilling(), store = FakeStore();
    await tester.pumpWidget(app(fake, store));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-class-class-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preview-monthly-billing')));
    await tester.pumpAndSettle();
    expect(fake.previews, 1);
    expect(fake.writes, 0);
    expect(find.textContaining('Ready: 1'), findsOneWidget);
    await reveal(tester, 'generate-monthly-billing');
    await tester.tap(find.byKey(
        const ValueKey('generate-monthly-billing')));
    await tester.pumpAndSettle();
    expect(fake.writes, 0);
    await tester.tap(find.byKey(
        const ValueKey('confirm-monthly-billing')));
    await tester.pumpAndSettle();
    expect(fake.writes, 1);
    expect(store.writes, 1);
    expect(store.clears, 1);
    expect(store.saved, isNull);
    expect(find.textContaining('Billing confirmed'), findsOneWidget);
  });

  testWidgets('BLOCKED item prevents batch generation', (tester) async {
    wide(tester);
    final fake = FakeBilling()..blocked = true;
    await tester.pumpWidget(app(fake, FakeStore()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-class-class-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preview-monthly-billing')));
    await tester.pumpAndSettle();
    await reveal(tester, 'generate-monthly-billing');
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('generate-monthly-billing')));
    expect(button.onPressed, isNull);
    expect(fake.writes, 0);
  });

  testWidgets('offline failure persists same request for exact retry',
      (tester) async {
    wide(tester);
    final fake = FakeBilling()..offline = true;
    final store = FakeStore();
    await tester.pumpWidget(app(fake, store));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bill-class-class-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preview-monthly-billing')));
    await tester.pumpAndSettle();
    await reveal(tester, 'generate-monthly-billing');
    await tester.tap(find.byKey(
      const ValueKey('generate-monthly-billing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(
      const ValueKey('confirm-monthly-billing')));
    await tester.pumpAndSettle();
    final requestId = store.saved!.requestId;
    expect(store.clears, 0);
    expect(find.byKey(const ValueKey('preview-monthly-billing')),
      findsNothing);
    fake.offline = false;
    await reveal(tester, 'retry-exact-billing');
    await tester.tap(find.byKey(const ValueKey('retry-exact-billing')));
    await tester.pumpAndSettle();
    expect(fake.writes, 2);
    expect(fake.lastIntent!.requestId, requestId);
    expect(store.clears, 1);
  });
}
