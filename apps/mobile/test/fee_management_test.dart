import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/classes/data/fee_repository.dart';
void main() {
  test('amount matches backend bounds and precision', () {
    for (final v in ['0', '-1', '1.001', '10000000000', 'NaN', '1e3']) {
      expect(validateFeeAmount(v), isNotNull);
    }
    for (final v in ['0.01', '2500', '9999999999.99']) {
      expect(validateFeeAmount(v), isNull);
    }
  });
  test('fee periods are half open and future versions are not current', () {
    const old = FeeVersion(2000, 10, '2026-12-01', '2027-01-01', 'MONTHLY');
    const next = FeeVersion(2500, 10, '2027-01-01', null, 'MONTHLY');
    expect(old.status('2026-12-31'), 'Current');
    expect(next.status('2026-12-31'), 'Upcoming');
    expect(old.status('2027-01-01'), 'Historical');
    expect(next.status('2027-01-01'), 'Current');
  });
}
