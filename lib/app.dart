import 'package:tuition_mobile_app/features/classes/data/class_repository.dart';
import 'package:flutter/material.dart';
import 'package:tuition_mobile_app/features/home/data/dashboard_repository.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/institute/data/institute_context_repository.dart';
import 'package:tuition_mobile_app/features/institute/presentation/providers/institute_provider.dart';

import 'package:tuition_mobile_app/core/router/app_router.dart';
import 'package:tuition_mobile_app/core/theme/app_theme.dart';
import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';
import 'package:tuition_mobile_app/features/auth/presentation/providers/auth_provider.dart';

class TuitionApp extends StatefulWidget {
  const TuitionApp({super.key, required this.authRepository, this.instituteSource, this.dashboardSource, this.classSource});

  final AuthRepository authRepository;
  final InstituteContextSource? instituteSource;
  final DashboardSource? dashboardSource;
  final ClassSource? classSource;

  @override
  State<TuitionApp> createState() => _TuitionAppState();
}

class _TuitionAppState extends State<TuitionApp> {
  late final AuthProvider _authProvider = AuthProvider(widget.authRepository);
  late final GoRouter _router = createAppRouter(_authProvider);
  late final InstituteProvider _instituteProvider = InstituteProvider(
    widget.instituteSource ?? InstituteContextRepository(Supabase.instance.client),
  );

  late final DashboardSource? _dashboardSource = widget.dashboardSource ??
      (widget.instituteSource == null ? DashboardRepository(Supabase.instance.client) : null);

  late final ClassSource? _classSource = widget.classSource ??
      (widget.instituteSource == null ? ClassRepository(Supabase.instance.client) : null);

  @override
  void initState() {
    super.initState();
    _authProvider.addListener(_syncInstituteUser);
    _syncInstituteUser();
  }

  void _syncInstituteUser() {
    _instituteProvider.bindUser(_authProvider.user?.id);
  }

  @override
  void dispose() {
    _authProvider.removeListener(_syncInstituteUser);
    _instituteProvider.dispose();
    _router.dispose();
    _authProvider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ClassSource?>.value(value: _classSource),
        Provider<DashboardSource?>.value(value: _dashboardSource),
        ChangeNotifierProvider<AuthProvider>.value(value: _authProvider),
        ChangeNotifierProvider<InstituteProvider>.value(value: _instituteProvider),
      ],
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
