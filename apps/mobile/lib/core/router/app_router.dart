import 'package:go_router/go_router.dart';

import 'package:tuition_mobile_app/core/router/app_routes.dart';
import 'package:tuition_mobile_app/features/auth/presentation/providers/auth_provider.dart';
import 'package:tuition_mobile_app/features/auth/presentation/screens/login_screen.dart';
import 'package:tuition_mobile_app/features/auth/presentation/screens/register_screen.dart';
import 'package:tuition_mobile_app/features/home/presentation/screens/home_screen.dart';

/// Builds the app router.
///
/// The router listens to [authProvider], so signing in or out automatically
/// moves the user between the auth screens and the home screen.
GoRouter createAppRouter(AuthProvider authProvider) {
  return GoRouter(
    initialLocation: AppRoutes.login,
    refreshListenable: authProvider,
    redirect: (context, state) {
      final isLoggedIn = authProvider.isAuthenticated;
      final isOnAuthRoute = AppRoutes.authRoutes.contains(
        state.matchedLocation,
      );

      if (!isLoggedIn) return isOnAuthRoute ? null : AppRoutes.login;
      if (isOnAuthRoute) return AppRoutes.home;
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.register,
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const HomeScreen(),
      ),
    ],
  );
}
