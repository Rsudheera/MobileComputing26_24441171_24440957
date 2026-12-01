import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';

/// Holds the signed-in user and exposes auth actions to the UI.
///
/// Notifies listeners whenever the Supabase auth state changes, which the
/// router uses to redirect between the auth screens and the home screen.
class AuthProvider extends ChangeNotifier {
  AuthProvider(this._repository) : _user = _repository.currentUser {
    _authSubscription = _repository.authStateChanges.listen(
      _onAuthStateChanged,
      onError: (Object error) => debugPrint('Auth state error: $error'),
    );
  }

  final AuthRepository _repository;
  late final StreamSubscription<AuthState> _authSubscription;
  User? _user;

  User? get user => _user;
  bool get isAuthenticated => _user != null;

  /// Throws [AuthFailure] if sign-in fails.
  Future<void> signIn({required String email, required String password}) {
    return _repository.signIn(email: email, password: password);
  }

  /// Throws [AuthFailure] if sign-up fails.
  Future<SignUpResult> signUp({
    required String email,
    required String password,
  }) {
    return _repository.signUp(email: email, password: password);
  }

  /// Throws [AuthFailure] if sign-out fails.
  Future<void> signOut() => _repository.signOut();

  void _onAuthStateChanged(AuthState state) {
    _user = state.session?.user;
    notifyListeners();
  }

  @override
  void dispose() {
    _authSubscription.cancel();
    super.dispose();
  }
}
