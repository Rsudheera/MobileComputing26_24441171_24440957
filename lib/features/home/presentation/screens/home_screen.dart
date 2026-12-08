import 'package:tuition_mobile_app/features/classes/data/class_repository.dart';
import 'package:flutter/material.dart';
import '../../data/dashboard_repository.dart';
import 'package:provider/provider.dart';
import 'package:tuition_mobile_app/core/widgets/app_snack_bar.dart';
import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';
import 'package:tuition_mobile_app/features/auth/presentation/providers/auth_provider.dart';
import 'package:tuition_mobile_app/features/institute/presentation/providers/institute_provider.dart';
import 'package:tuition_mobile_app/features/institute/presentation/screens/institute_registration_screen.dart';
import 'package:tuition_mobile_app/features/institute/presentation/screens/institute_selection_screen.dart';
import 'package:tuition_mobile_app/core/navigation/institute_shell.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  bool _registering = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && !_registering) {
      context.read<InstituteProvider>().refresh();
    }
  }

  Future<void> _signOut() async {
    try {
      await context.read<AuthProvider>().signOut();
    } on AuthFailure catch (e) {
      if (mounted) showAppSnackBar(context, e.message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<InstituteProvider>();
    if (provider.state == InstituteLoadState.loading ||
        provider.state == InstituteLoadState.idle) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (provider.state == InstituteLoadState.failed) {
      return Scaffold(
        appBar: AppBar(title: const Text('Institute access'), actions: [
          IconButton(onPressed: _signOut, icon: const Icon(Icons.logout)),
        ]),
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Could not verify institute access.'),
          FilledButton(onPressed: provider.refresh, child: const Text('Retry')),
        ])),
      );
    }
    if (provider.institutes.isEmpty) {
      if (_registering) {
        return InstituteRegistrationScreen(
          onRegistered: () {
            setState(() => _registering = false);
            provider.refresh();
          },
          onSignOut: _signOut,
        );
      }
      return Scaffold(
        appBar: AppBar(title: const Text('Institute access'), actions: [
          IconButton(onPressed: _signOut, icon: const Icon(Icons.logout)),
        ]),
        body: Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('No active institute access. If you are a staff member, contact your institute owner.'),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => setState(() => _registering = true),
              child: const Text('Register a new institute')),
            TextButton(onPressed: provider.refresh, child: const Text('Check access again')),
          ]),
        )),
      );
    }
    final active = provider.active;
    if (active == null) {
      return InstituteSelectionScreen(
        institutes: provider.institutes, onSelect: provider.select,
        onRefresh: provider.refresh, onSignOut: _signOut,
      );
    }
    return InstituteShell(
      key: ValueKey(active.id),
      institute: active,
      classSource: context.read<ClassSource?>(),
      dashboardSource: context.read<DashboardSource?>(),
      onRefresh: provider.refresh,
      onSignOut: _signOut,
      onSwitch: provider.institutes.length > 1 ? provider.clearSelection : null,
      email: context.watch<AuthProvider>().user?.email ?? '',
    );
  }
}
