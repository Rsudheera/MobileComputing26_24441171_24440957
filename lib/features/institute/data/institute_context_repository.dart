import 'package:supabase_flutter/supabase_flutter.dart';
import 'models/institute_context.dart';

abstract class InstituteContextSource {
  Future<List<InstituteContext>> load(String userId);
}

class InstituteContextRepository implements InstituteContextSource {
  InstituteContextRepository(this.client);
  final SupabaseClient client;

  @override
  Future<List<InstituteContext>> load(String userId) async {
    if (client.auth.currentUser?.id != userId) {
      throw StateError('Session changed');
    }
    final memberships = await client.from('institute_memberships')
        .select('id,institute_id,user_id,role,status')
        .eq('user_id', userId).eq('status', 'ACTIVE');
    final institutes = await client.from('institutes')
        .select('id,institute_code,name,timezone,status')
        .eq('status', 'ACTIVE');
    final result = <InstituteContext>[];
    for (final m in memberships) {
      final matching = institutes.where((i) => i['id'] == m['institute_id']);
      if (matching.isEmpty) continue;
      final i = matching.single;
      final role = switch (m['role']) {
        'OWNER_ADMIN' => InstituteRole.ownerAdmin,
        'ADMIN_STAFF' => InstituteRole.adminStaff,
        _ => throw StateError('Unknown membership role'),
      };
      final grants = <String>{};
      if (role == InstituteRole.adminStaff) {
        final rows = await client.from('membership_permissions')
            .select('permission_code')
            .eq('institute_id', i['id'] as String)
            .eq('membership_id', m['id'] as String);
        grants.addAll(rows.map((p) => p['permission_code'] as String));
      }
      result.add(InstituteContext(
        id: i['id'] as String, code: i['institute_code'] as String,
        name: i['name'] as String, timezone: i['timezone'] as String,
        membershipId: m['id'] as String, role: role, grants: grants,
      ));
    }
    if (client.auth.currentUser?.id != userId) {
      throw StateError('Session changed');
    }
    result.sort((a, b) => a.name.compareTo(b.name));
    return result;
  }
}
