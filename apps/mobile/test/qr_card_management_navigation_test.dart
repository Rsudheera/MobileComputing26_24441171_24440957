import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/cards/data/class_card_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/fee_obligation_repository.dart';
import 'package:tuition_mobile_app/features/payments/presentation/fee_obligation_screen.dart';

class PaidObligations implements FeeObligationSource {
  @override
  Future<ObligationPage> load(String instituteId, ObligationQuery query,
      {String? afterDueDate, String? afterId}) async {
    return ObligationPage(
      items: [
        const ObligationEntry(
          id: 'paid-obligation', studentId: 'student-1',
          studentCode: 'ST001', studentName: 'Synthetic Student',
          classId: 'class-1', classCode: 'M10',
          className: 'Mathematics',
          periodStart: '2026-12-01', periodEnd: '2027-01-01',
          dueDate: '2026-12-15',
          amount: '2000.00', paid: '2000.00', outstanding: '0.00',
          settlement: 'PAID', dueStatus: 'PAID',
        ),
      ],
      summary: const ObligationSummary(
        count: 1, paidCount: 1, outstandingCount: 0,
        overdueCount: 0, zeroCount: 0,
        generated: '2000.00', paid: '2000.00',
        outstanding: '0.00', overdue: '0.00',
      ),
      asOf: '2026-12-26',
      hasMore: false,
    );
  }
}

class CardHistoryFake implements ClassCardSource {
  int reads = 0;
  String? lastObligation;
  bool fail = false;

  @override
  Future<CardHistoryPage> history(String institute, String obligation,
      {int? beforeVersion}) async {
    reads++;
    lastObligation = obligation;
    if (fail) throw StateError('simulated network failure');
    return const CardHistoryPage([
      ClassCard(
        id: 'card-1', obligationId: 'paid-obligation', version: 1,
        status: 'ACTIVE', issuedAt: '2026-12-26T08:00:00Z',
      ),
    ], false, null);
  }

  @override
  Future<CardActionResult> issue(String institute, String obligation) async {
    throw UnimplementedError();
  }

  @override
  Future<CardActionResult> change(
      String institute, String cardId, String operation, String reason) async {
    throw UnimplementedError();
  }
}

Widget app(CardHistoryFake source) => MaterialApp(
  home: Scaffold(body: FeeObligationScreen(
    source: PaidObligations(),
    instituteId: 'institute-1', timezone: 'Asia/Colombo',
    cardSource: source,
  )),
);

void main() {
  testWidgets('paid card action navigates and shows active card history',
      (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final cards = CardHistoryFake();
    await tester.pumpWidget(app(cards));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('open-qr-cards-paid-obligation'));
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, 'QR card management'), findsOneWidget);
    expect(find.text('QR card lifecycle'), findsOneWidget);
    expect(find.textContaining('Card v1 · ACTIVE'), findsOneWidget);
    expect(cards.reads, 1);
    expect(cards.lastObligation, 'paid-obligation');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-qr-cards-paid-obligation')),
        findsOneWidget);
    expect(find.text('QR card lifecycle'), findsNothing);
  });

  testWidgets('card API error appears on opened page with refresh action',
      (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final cards = CardHistoryFake()..fail = true;
    await tester.pumpWidget(app(cards));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('open-qr-cards-paid-obligation'));
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to confirm card operation'),
      findsOneWidget);
    cards.fail = false;
    await tester.tap(find.text('Refresh card history'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Card v1 · ACTIVE'), findsOneWidget);
    expect(cards.reads, 2);
  });
}
