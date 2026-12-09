import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class DashboardData {
  const DashboardData(this.activeClasses, this.todayCount, this.today, this.upcoming);
  final int activeClasses, todayCount;
  final List<DashboardSession> today, upcoming;
}

class DashboardSession {
  const DashboardSession(this.name, this.venue, this.start, this.end, this.status);
  final String name, venue, status;
  final DateTime start, end;
}

abstract class DashboardSource {
  Future<DashboardData> load(String instituteId, String timezone);
}

class DashboardRepository implements DashboardSource {
  DashboardRepository(this.client) {
    tzdata.initializeTimeZones();
  }
  final SupabaseClient client;

  @override
  Future<DashboardData> load(String instituteId, String timezone) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) {
      throw StateError('Not signed in');
    }
    final location = tz.getLocation(timezone);
    final now = tz.TZDateTime.now(location);
    final date = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final classes = await client.from('classes').count(CountOption.exact)
        .eq('institute_id', instituteId).isFilter('archived_at', null);
    final todayCount = await client.from('sessions').count(CountOption.exact)
        .eq('institute_id', instituteId).eq('session_date', date)
        .inFilter('status', ['SCHEDULED', 'COMPLETED']);
    const columns = 'id,starts_at,ends_at,venue_name,status,classes(name)';
    final today = await client.from('sessions').select(columns)
        .eq('institute_id', instituteId).eq('session_date', date)
        .inFilter('status', ['SCHEDULED', 'COMPLETED'])
        .order('starts_at').order('id').limit(10);
    final upcoming = await client.from('sessions').select(columns)
        .eq('institute_id', instituteId).eq('status', 'SCHEDULED')
        .gt('session_date', date).order('starts_at').order('id').limit(5);
    if (client.auth.currentUser?.id != userId) {
      throw StateError('Session changed');
    }
    DashboardSession parse(Map<String, dynamic> row) => DashboardSession(
      (row['classes'] as Map?)?['name'] as String? ?? 'Class',
      row['venue_name'] as String,
      tz.TZDateTime.from(DateTime.parse(row['starts_at'] as String), location),
      tz.TZDateTime.from(DateTime.parse(row['ends_at'] as String), location),
      row['status'] as String,
    );
    return DashboardData(classes, todayCount, today.map(parse).toList(),
        upcoming.map(parse).toList());
  }
}
