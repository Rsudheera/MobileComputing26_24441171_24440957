/// Form field validators. Each returns an error message, or `null` if valid.
abstract final class Validators {
  /// Supabase's default minimum password length.
  static const minPasswordLength = 6;

  static final _emailRegExp = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Email is required';
    if (!_emailRegExp.hasMatch(email)) return 'Enter a valid email address';
    return null;
  }

  /// Password rules for creating an account.
  static String? newPassword(String? value) {
    if (value == null || value.isEmpty) return 'Password is required';
    if (value.length < minPasswordLength) {
      return 'Password must be at least $minPasswordLength characters';
    }
    return null;
  }

  static String? confirmPassword(String? value, String password) {
    if (value == null || value.isEmpty) return 'Please confirm your password';
    if (value != password) return 'Passwords do not match';
    return null;
  }

  static String? notEmpty(String? value, {required String fieldName}) {
    if (value == null || value.trim().isEmpty) return '$fieldName is required';
    return null;
  }
}
