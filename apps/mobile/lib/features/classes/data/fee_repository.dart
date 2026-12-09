import 'package:supabase_flutter/supabase_flutter.dart';

class FeeVersion {
  const FeeVersion(this.amount, this.day, this.from, this.to, this.cycle);
  final num amount;
  final int? day;
  final String from, cycle;
  final String? to;
  String status(String today) {
    if (from.compareTo(today) > 0) {
      return 'Upcoming';
    }
    return to != null && to!.compareTo(today) <= 0 ? 'Historical' : 'Current';
  }
  factory FeeVersion.fromJson(Map<String, dynamic> row) => FeeVersion(
    row['amount'] as num, (row['due_date_rule'] as Map)['day'] as int?,
    row['effective_from'] as String, row['effective_to'] as String?,
    row['fee_cycle'] as String);
}

String? validateFeeAmount(String value) {
  final v = value.trim();
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(v) ||
      (num.tryParse(v) ?? 0) <= 0) {
    return 'Enter a positive LKR amount with at most two decimals';
  }
  return null;
}

abstract class FeeSource {
  Future<List<FeeVersion>> loadFees(String instituteId, String classId);
  Future<void> setFee(String instituteId, String classId, String amount, int day, String from);
}

class FeeRepository implements FeeSource {
  FeeRepository(this.client);
  final SupabaseClient client;
  String _user() => client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  @override
  Future<List<FeeVersion>> loadFees(String instituteId, String classId) async {
    final user = _user();
    final result = <FeeVersion>[];
    String? cursor;
    while (true) {
      var query = client.from('class_fee_settings')
        .select('amount,due_date_rule,effective_from,effective_to,fee_cycle')
        .eq('institute_id', instituteId).eq('class_id', classId);
      if (cursor != null) {
        query = query.lt('effective_from', cursor);
      }
      final rows = await query.order('effective_from', ascending: false).limit(200);
      if (_user() != user) {
        throw StateError('Session changed');
      }
      result.addAll(rows.map(FeeVersion.fromJson));
      if (rows.length < 200) {
        return result;
      }
      cursor = rows.last['effective_from'] as String;
    }
  }
  @override
  Future<void> setFee(String instituteId, String classId, String amount, int day, String from) async {
    final user = _user();
    final result = await client.rpc('class_operation', params: {
      'target_institute_id': instituteId, 'operation': 'SET_MONTHLY_FEE',
      'payload': {'class_id': classId, 'amount': amount.trim(), 'due_day': day, 'effective_from': from},
    });
    if (_user() != user || result is! Map || result['id'] is! String ||
        result['operation'] != 'SET_MONTHLY_FEE') {
      throw StateError('Fee change could not be confirmed');
    }
  }
}

String feeError(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') {
      return 'You do not have permission to change fees.';
    }
    if (error.code == '22023' || error.code == '23505' || error.code == '23P01') {
      return 'Fee configuration rejected. Check the amount, due day and latest effective date.';
    }
  }
  return 'Fee change could not be confirmed. Check the refreshed history before retrying.';
}
