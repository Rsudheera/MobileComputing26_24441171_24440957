import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/payments/data/monthly_billing_repository.dart';

final classId = '11111111-1111-4111-8111-111111111111';
final studentId = '22222222-2222-4222-8222-222222222222';

Map<String, dynamic> quote() => {
  'status': 'PREVIEW', 'binding': false,
  'month_start': '2026-12-01', 'currency': 'LKR',
  'class_ids': [classId],
  'ready_count': 1, 'existing_count': 0,
  'skipped_count': 0, 'blocked_count': 0,
  'new_total': 2000,
  'items': [{
    'class_id': classId, 'student_id': studentId,
    'status': 'READY',
    'preview': {
      'status': 'PREVIEW', 'binding': false,
      'class_id': classId, 'student_id': studentId,
      'scheduled_days': 4, 'eligible_days': 4,
      'amount': 2000, 'currency': 'LKR',
      'scheduled_dates': ['2026-12-04', '2026-12-11',
        '2026-12-18', '2026-12-25'],
    },
  }],
};

MonthlyBillingPreview parse(Map<String, dynamic> raw) =>
    MonthlyBillingPreview.parse(raw,
      instituteId: 'institute', selectedClassIds: [classId],
      month: '2026-12-01');

BillingBatchIntent intent() => BillingBatchIntent(
  accountId: 'account', instituteId: 'institute',
  membershipId: 'member',
  requestId: '33333333-3333-4333-8333-333333333333',
  month: '2026-12-01', classIds: [classId], preview: quote());

void main() {
  test('only valid first day month is accepted', () {
    expect(validBillingMonth('2026-12-01'), true);
    expect(validBillingMonth('2026-12-02'), false);
    expect(validBillingMonth('2026-13-01'), false);
    expect(validBillingMonth('2026-12-01T00:00:00Z'), false);
  });

  test('ready preview has full frozen nonbinding server payload', () {
    final p = parse(quote());
    expect(p.ready, 1);
    expect(p.canGenerate, true);
    expect(p.items.single.preview!['scheduled_days'], 4);
    expect(p.items.single.status, 'READY');
  });

  test('server counts and class selection cannot be tampered', () {
    expect(() => parse({...quote(), 'ready_count': 2}),
      throwsFormatException);
    expect(() => parse({...quote(), 'class_ids': ['foreign']}),
      throwsFormatException);
    expect(() => parse({...quote(), 'new_total': '-1'}),
      throwsFormatException);
    expect(() => parse({...quote(), 'binding': true}),
      throwsFormatException);
    expect(() => parse({...quote(), 'items': [
      ...(quote()['items'] as List), ...(quote()['items'] as List)
    ]}), throwsFormatException);
  });

  test('blocked batch cannot be generated even when READY exists', () {
    final entry = {
      'class_id': classId, 'student_id': 'student-2',
      'status': 'BLOCKED', 'reason': 'NO_SCHEDULE',
    };
    final p = parse({...quote(),
      'blocked_count': 1,
      'items': [...(quote()['items'] as List), entry],
    });
    expect(p.blocked, 1);
    expect(p.canGenerate, false);
  });

  test('original preview and request key survive serialization', () {
    final value = intent();
    final saved = BillingBatchIntent.fromJson(value.toJson());
    expect(saved.requestId, value.requestId);
    expect(saved.preview, value.preview);
    expect(saved.classIds, [classId]);
  });

  test('completed confirmation requires matching request and counters', () {
    final response = {
      'status': 'COMPLETED', 'request_id': intent().requestId,
      'currency': 'LKR', 'created_count': 1,
      'existing_count': 0, 'skipped_count': 0,
      'items': [{
        'class_id': classId, 'student_id': studentId,
        'status': 'CREATED', 'obligation_id': 'obligation',
        'amount': 2000,
      }],
    };
    final result = BillingBatchResult.parse(response, intent());
    expect(result.created, 1);
    expect(() => BillingBatchResult.parse({
      ...response, 'request_id': 'foreign',
    }, intent()), throwsFormatException);
    expect(() => BillingBatchResult.parse({
      ...response, 'created_count': 0,
    }, intent()), throwsFormatException);
  });

  test('ambiguous transport never claims a confirmed invoice', () {
    expect(billingBatchFailure(StateError('offline')),
        contains('outcome is unknown'));
  });
}
