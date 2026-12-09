import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:tuition_mobile_app/app.dart';
import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';

import 'package:tuition_mobile_app/features/institute/data/institute_context_repository.dart';
import 'package:tuition_mobile_app/features/institute/data/models/institute_context.dart';

class FakeInstituteSource implements InstituteContextSource {
  @override
  Future<List<InstituteContext>> load(String userId) async => [
    InstituteContext(id: 'test-institute', code: 'TEST', name: 'Test institute',
      timezone: 'Asia/Colombo', membershipId: 'test-membership',
      role: InstituteRole.ownerAdmin, grants: const {}),
  ];
}

/// In-memory stand-in for Supabase auth.
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({User? signedInUser}) : _user = signedInUser;

  final _authStates = StreamController<AuthState>.broadcast();
  User? _user;

  SignUpResult signUpResult = SignUpResult.emailConfirmationRequired;
  AuthFailure? signInFailure;
  int signInCalls = 0;

  @override
  User? get currentUser => _user;

  @override
  Stream<AuthState> get authStateChanges => _authStates.stream;

  @override
  Future<void> signIn({required String email, required String password}) async {
    signInCalls++;
    if (signInFailure != null) throw signInFailure!;
    _signInAs(email);
  }

  @override
  Future<SignUpResult> signUp({
    required String email,
    required String password,
  }) async {
    if (signUpResult == SignUpResult.signedIn) _signInAs(email);
    return signUpResult;
  }

  @override
  Future<void> signOut() async {
    _user = null;
    _authStates.add(const AuthState(AuthChangeEvent.signedOut, null));
  }

  void _signInAs(String email) {
    final user = fakeUser(email);
    _user = user;
    _authStates.add(
      AuthState(
        AuthChangeEvent.signedIn,
        Session(accessToken: 'token', tokenType: 'bearer', user: user),
      ),
    );
  }
}

User fakeUser(String email) => User(
  id: 'user-1',
  appMetadata: const {},
  userMetadata: const {},
  aud: 'authenticated',
  email: email,
  createdAt: '2026-01-01T00:00:00Z',
);

const welcomeText = 'Test institute';

Finder field(String label) => find.widgetWithText(TextFormField, label);

Future<void> pumpApp(WidgetTester tester, FakeAuthRepository repo) async {
  await tester.pumpWidget(TuitionApp(authRepository: repo, instituteSource: FakeInstituteSource()));
  await tester.pumpAndSettle();
}

/// Lets any visible snack bar time out so no timers are left pending.
Future<void> dismissSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('signed-out user starts on the login screen', (tester) async {
    await pumpApp(tester, FakeAuthRepository());

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text(welcomeText), findsNothing);
  });

  testWidgets('signed-in user starts on the home screen', (tester) async {
    await pumpApp(
      tester,
      FakeAuthRepository(signedInUser: fakeUser('admin@school.lk')),
    );

    expect(find.text(welcomeText), findsOneWidget);
    expect(find.textContaining('Owner administrator'), findsOneWidget);
  });

  testWidgets('login validates fields before calling Supabase', (tester) async {
    final repo = FakeAuthRepository();
    await pumpApp(tester, repo);

    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.text('Email is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);
    expect(repo.signInCalls, 0);
  });

  testWidgets('successful login redirects to home', (tester) async {
    await pumpApp(tester, FakeAuthRepository());

    await tester.enterText(field('Email'), 'admin@school.lk');
    await tester.enterText(field('Password'), 'secret123');
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.text(welcomeText), findsOneWidget);
  });

  testWidgets('failed login shows the error and stays on login', (
    tester,
  ) async {
    final repo = FakeAuthRepository()
      ..signInFailure = const AuthFailure('Invalid login credentials');
    await pumpApp(tester, repo);

    await tester.enterText(field('Email'), 'admin@school.lk');
    await tester.enterText(field('Password'), 'wrong-pass');
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.text('Invalid login credentials'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    await dismissSnackBars(tester);
  });

  Future<void> fillRegisterForm(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, 'Register'));
    await tester.pumpAndSettle();
    expect(find.text('Create an account'), findsOneWidget);

    await tester.enterText(field('Email'), 'new@school.lk');
    await tester.enterText(field('Password'), 'secret123');
    await tester.enterText(field('Confirm password'), 'secret123');
    await tester.tap(find.widgetWithText(FilledButton, 'Register'));
    await tester.pumpAndSettle();
  }

  testWidgets('register with email confirmation returns to login', (
    tester,
  ) async {
    await pumpApp(tester, FakeAuthRepository());

    await fillRegisterForm(tester);

    expect(find.textContaining('Check your email'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Create an account'), findsNothing);
    await dismissSnackBars(tester);
  });

  testWidgets('register without email confirmation goes to home', (
    tester,
  ) async {
    final repo = FakeAuthRepository()..signUpResult = SignUpResult.signedIn;
    await pumpApp(tester, repo);

    await fillRegisterForm(tester);

    expect(find.text(welcomeText), findsOneWidget);
    expect(find.text('Create an account'), findsNothing);
  });

  testWidgets('register rejects mismatched passwords', (tester) async {
    await pumpApp(tester, FakeAuthRepository());
    await tester.tap(find.widgetWithText(TextButton, 'Register'));
    await tester.pumpAndSettle();

    await tester.enterText(field('Email'), 'new@school.lk');
    await tester.enterText(field('Password'), 'secret123');
    await tester.enterText(field('Confirm password'), 'secret999');
    await tester.tap(find.widgetWithText(FilledButton, 'Register'));
    await tester.pumpAndSettle();

    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(find.text('Create an account'), findsOneWidget);
  });

  testWidgets('logging out returns to login', (tester) async {
    await pumpApp(
      tester,
      FakeAuthRepository(signedInUser: fakeUser('admin@school.lk')),
    );

    await tester.tap(find.byTooltip('Account menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text(welcomeText), findsNothing);
  });
}
