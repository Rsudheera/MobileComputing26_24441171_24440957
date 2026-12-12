import '../../teachers/data/teacher_conflict_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

class ScheduleRule {
  const ScheduleRule({required this.id, required this.weekday, required this.start,
    required this.end, required this.venue, required this.from, this.to, this.active = true});
  final String id, start, end, venue, from;
  final int weekday;
  final String? to;
  final bool active;
  factory ScheduleRule.fromJson(Map<String, dynamic> row) => ScheduleRule(
    id: row['id'] as String, weekday: row['weekday'] as int,
    start: row['start_local_time'] as String, end: row['end_local_time'] as String,
    venue: row['venue_name'] as String, from: row['effective_from'] as String,
    to: row['effective_to'] as String?, active: row['active'] as bool);
  String status(String today) {
    if (!active) {
      return 'Inactive';
    }
    if (from.compareTo(today) > 0) {
      return 'Upcoming';
    }
    return to != null && to!.compareTo(today) <= 0 ? 'Historical' : 'Current';
  }
  bool get canReplace => active && to == null;
}

String? validateSchedule(String start, String end, String venue) {
  final pattern = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9]([.][0-9]{1,6})?)?$');
  if (!pattern.hasMatch(start) || !pattern.hasMatch(end)) {
    return 'Use valid 24-hour times (HH:mm).';
  }
  String normalize(String v) => v.length == 5 ? '$v:00.000000' :
      (v.contains('.') ? v.padRight(15, '0') : '$v.000000');
  if (normalize(end).compareTo(normalize(start)) <= 0) {
    return 'End time must be after start time on the same day.';
  }
  if (venue.trim().isEmpty || venue.trim().runes.length > 200) {
    return 'Enter a venue of 1–200 characters.';
  }
  return null;
}

abstract class TimetableSource {
  Future<List<ScheduleRule>> load(String instituteId, String classId);
  Future<void> save(String instituteId, String classId, ScheduleRule rule, {String? replaceId});
}

class TimetableRepository implements TimetableSource {
  TimetableRepository(this.client);
  final SupabaseClient client;
  String _user() => client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  @override
  Future<List<ScheduleRule>> load(String instituteId, String classId) async {
    final user = _user();
    final result = <ScheduleRule>[];
    String? cursor;
    while (true) {
      if (_user() != user) {
        throw StateError('Session changed');
      }
      var query = client.from('class_schedule_rules')
        .select('id,weekday,start_local_time,end_local_time,venue_name,effective_from,effective_to,active')
        .eq('institute_id', instituteId).eq('class_id', classId);
      if (cursor != null) {
        query = query.gt('id', cursor);
      }
      final rows = await query.order('id').limit(200);
      if (_user() != user) {
        throw StateError('Session changed');
      }
      result.addAll(rows.map(ScheduleRule.fromJson));
      if (rows.length < 200) {
        break;
      }
      cursor = rows.last['id'] as String;
    }
    result.sort((a,b) {
      final day = a.weekday.compareTo(b.weekday);
      if (day != 0) {
        return day;
      }
      final time = a.start.compareTo(b.start);
      return time != 0 ? time : b.from.compareTo(a.from);
    });
    return result;
  }
  @override
  Future<void> save(String instituteId, String classId, ScheduleRule rule, {String? replaceId}) async {
    final user = _user();
    final result = await client.rpc('class_operation', params: {
      'target_institute_id': instituteId, 'operation': 'SET_SCHEDULE',
      'payload': {'class_id': classId, 'weekday': rule.weekday,
        'start_local_time': rule.start, 'end_local_time': rule.end,
        'venue_name': rule.venue.trim(), 'effective_from': rule.from,
        if (replaceId != null) 'replace_rule_id': replaceId},
    });
    if (_user() != user || result is! Map || result['id'] is! String ||
        result['operation'] != 'SET_SCHEDULE') {
      throw StateError('Schedule change could not be confirmed');
    }
  }
}
String timetableError(Object error) {
  final teacherMessage = teacherConflictMessage(error);
  if (teacherMessage != null) return teacherMessage;
  if (error is PostgrestException) {
    if (error.code == '23P01') {
      return 'Timetable conflict: this class or venue overlaps another schedule.';
    }
    if (error.code == '42501') {
      return 'You do not have permission to change this timetable.';
    }
    if (error.code == '22023' || error.code == '23505') {
      return 'Schedule rejected. Check the dates, times and existing rules.';
    }
  }
  return 'Schedule change could not be confirmed. Check the refreshed timetable before retrying.';
}
