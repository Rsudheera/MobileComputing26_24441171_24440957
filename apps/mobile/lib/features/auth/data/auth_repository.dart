import 'package:supabase_flutter/supabase_flutter.dart';

/// An auth error with a message that is safe to show to the user.
class AuthFailure implements Exception {
  const AuthFailure(this.message);

  final String message;

  @override
  String toString() => 'AuthFailure: $message';
}

enum SignUpResult {
  /// The account was created and the user is now signed in.
  signedIn,

  /// The account was created, but the user must confirm their email
  /// before they can log in ("Confirm email" is enabled in Supabase).
  emailConfirmationRequired,
}

/// Wraps Supabase Auth. All Supabase auth calls go through this class, and
/// every failure is converted into an [AuthFailure].
class AuthRepository {
  AuthRepository(this._client);

  final SupabaseClient _client;

  GoTrueClient get _auth => _client.auth;

  User? get currentUser => _auth.currentUser;

  Stream<AuthState> get authStateChanges => _auth.onAuthStateChange;

  Future<void> signIn({required String email, required String password}) {
    return _guard(
      () => _auth.signInWithPassword(email: email, password: password),
    );
  }

  Future<SignUpResult> signUp({
    required String email,
    required String password,
  }) async {
    final response = await _guard(
      () => _auth.signUp(email: email, password: password),
    );

    // When email confirmation is on, Supabase does not return an error for an
    // email that is already registered. It returns a user with no identities.
    final identities = response.user?.identities;
    if (identities != null && identities.isEmpty) {
      throw const AuthFailure('An account with this email already exists.');
    }

    return response.session != null
        ? SignUpResult.signedIn
        : SignUpResult.emailConfirmationRequired;
  }

  Future<void> signOut() => _guard(_auth.signOut);

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AuthRetryableFetchException {
      throw const AuthFailure(
        'Unable to connect. Check your internet connection and try again.',
      );
    } on AuthException catch (e) {
      throw AuthFailure(e.message);
    } on Exception {
      throw const AuthFailure('Something went wrong. Please try again.');
    }
  }
}
