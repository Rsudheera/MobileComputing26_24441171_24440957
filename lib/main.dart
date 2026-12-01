import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:tuition_mobile_app/app.dart';
import 'package:tuition_mobile_app/core/config/env.dart';
import 'package:tuition_mobile_app/features/auth/data/auth_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Env.load();
  await Supabase.initialize(
    url: Env.supabaseUrl,
    publishableKey: Env.supabasePublishableKey,
  );

  runApp(TuitionApp(authRepository: AuthRepository(Supabase.instance.client)));
}
