import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:tuition_mobile_app/core/router/app_router.dart';
import 'package:tuition_mobile_app/core/theme/app_theme.dart';
import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';
import 'package:tuition_mobile_app/features/auth/presentation/providers/auth_provider.dart';

class TuitionApp extends StatefulWidget {
  const TuitionApp({super.key, required this.authRepository});

  final AuthRepository authRepository;

  @override
  State<TuitionApp> createState() => _TuitionAppState();
}

class _TuitionAppState extends State<TuitionApp> {
  late final AuthProvider _authProvider = AuthProvider(widget.authRepository);
  late final GoRouter _router = createAppRouter(_authProvider);

  @override
  void dispose() {
    _router.dispose();
    _authProvider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AuthProvider>.value(
      value: _authProvider,
      child: MaterialApp.router(
        title: 'School Management System',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        routerConfig: _router,
      ),
    );
  }
}
