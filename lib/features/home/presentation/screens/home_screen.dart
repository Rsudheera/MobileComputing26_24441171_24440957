import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/core/widgets/app_snack_bar.dart';
import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';
import 'package:tuition_mobile_app/features/auth/presentation/providers/auth_provider.dart';
import 'package:tuition_mobile_app/features/institute/data/institute_repository.dart';
import 'package:tuition_mobile_app/features/institute/presentation/screens/institute_registration_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late Future<List<Map<String, dynamic>>> _institutes;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _institutes = InstituteRepository(Supabase.instance.client).listInstitutes();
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
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _institutes,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(title: const Text('Institute access'), actions: [
              IconButton(onPressed: _signOut, icon: const Icon(Icons.logout)),
            ]),
            body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Could not check your institute access.'),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => setState(_refresh), child: const Text('Retry')),
            ])),
          );
        }
        final institutes = snapshot.data!;
        if (institutes.isEmpty) {
          return InstituteRegistrationScreen(
            onRegistered: () => setState(_refresh),
            onSignOut: _signOut,
          );
        }
        return Scaffold(
          appBar: AppBar(title: const Text('Your institutes'), actions: [
            IconButton(onPressed: _signOut, icon: const Icon(Icons.logout)),
          ]),
          body: ListView(children: [
            for (final item in institutes) ListTile(
              leading: const Icon(Icons.school),
              title: Text(item['name'] as String? ?? ''),
              subtitle: Text(item['institute_code'] as String? ?? ''),
            ),
            const Padding(padding: EdgeInsets.all(16),
              child: Text('Institute registration is complete. Operational dashboard comes next.')),
          ]),
        );
      },
    );
  }
}
