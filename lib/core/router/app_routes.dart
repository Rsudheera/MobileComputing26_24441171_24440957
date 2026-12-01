/// Route paths used across the app.
abstract final class AppRoutes {
  static const login = '/login';
  static const register = '/register';
  static const home = '/home';

  /// Routes that are only meant for signed-out users.
  static const authRoutes = {login, register};
}
