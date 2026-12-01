import 'package:flutter_test/flutter_test.dart';

import 'package:tuition_mobile_app/core/utils/validators.dart';

void main() {
  group('Validators.email', () {
    test('rejects empty input', () {
      expect(Validators.email(null), isNotNull);
      expect(Validators.email('   '), isNotNull);
    });

    test('rejects malformed addresses', () {
      expect(Validators.email('user'), isNotNull);
      expect(Validators.email('user@'), isNotNull);
      expect(Validators.email('user@school'), isNotNull);
      expect(Validators.email('us er@school.lk'), isNotNull);
    });

    test('accepts valid addresses, ignoring surrounding spaces', () {
      expect(Validators.email('admin@school.lk'), isNull);
      expect(Validators.email('  admin@school.lk  '), isNull);
    });
  });

  group('Validators.newPassword', () {
    test('requires a value', () {
      expect(Validators.newPassword(''), isNotNull);
    });

    test('enforces the minimum length', () {
      final tooShort = 'a' * (Validators.minPasswordLength - 1);
      final longEnough = 'a' * Validators.minPasswordLength;
      expect(Validators.newPassword(tooShort), isNotNull);
      expect(Validators.newPassword(longEnough), isNull);
    });
  });

  group('Validators.confirmPassword', () {
    test('requires a value', () {
      expect(Validators.confirmPassword('', 'secret123'), isNotNull);
    });

    test('must match the password', () {
      expect(Validators.confirmPassword('secret124', 'secret123'), isNotNull);
      expect(Validators.confirmPassword('secret123', 'secret123'), isNull);
    });
  });

  group('Validators.notEmpty', () {
    test('uses the field name in the message', () {
      expect(
        Validators.notEmpty(' ', fieldName: 'Password'),
        'Password is required',
      );
      expect(Validators.notEmpty('x', fieldName: 'Password'), isNull);
    });
  });
}
