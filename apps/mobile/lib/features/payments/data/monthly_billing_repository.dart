import 'package:supabase_flutter/supabase_flutter.dart';

const batchItemStatuses = {'READY', 'EXISTING', 'SKIPPED', 'BLOCKED'};

bool validBillingMonth(String month) =>
    RegExp(r'^\d{4}-(0[1-9]|1[0-2])-01$').hasMatch(month) &&
    DateTime.tryParse(month) != null;

class BatchFeeItem {
  BatchFeeItem(this.classId, this.studentId, this.status, this.reason,
      this.amount, this.preview);
  final String classId, studentId, status;
  final String? reason, amount;
  final Map<String, dynamic>? preview;

  factory BatchFeeItem.parse(Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid billing item');
    final row = Map<String, dynamic>.from(raw);
    if (row['class_id'] is! String || row['student_id'] is! String ||
        !batchItemStatuses.contains(row['status'])) {
      throw const FormatException('Invalid class or student billing item');
    }
    final status = row['status'] as String;
    final p = row['preview'];
    if (status == 'READY' && (p is! Map ||
        p['status'] != 'PREVIEW' || p['binding'] != false ||
        p['class_id'] != row['class_id'] ||
        p['student_id'] != row['student_id'])) {
      throw const FormatException('Invalid binding fee preview');
    }
    return BatchFeeItem(
      row['class_id'] as String,
      row['student_id'] as String,
      status,
      row['reason'] as String?,
      row['amount']?.toString() ?? (p is Map ? p['amount']?.toString() : null),
      p is Map ? Map<String, dynamic>.from(p) : null,
    );
  }
}

class MonthlyBillingPreview {
  MonthlyBillingPreview({
    required this.raw, required this.instituteId,
    required this.classIds, required this.month, required this.items,
    required this.ready, required this.existing, required this.skipped,
    required this.blocked, required this.newTotal,
  });
  final Map<String, dynamic> raw;
  final String instituteId, month, newTotal;
  final List<String> classIds;
  final List<BatchFeeItem> items;
  final int ready, existing, skipped, blocked;

  bool get canGenerate => blocked == 0 && ready > 0;

  factory MonthlyBillingPreview.parse(Map<String, dynamic> data, {
    required String instituteId, required List<String> selectedClassIds,
    required String month,
  }) {
    if (data['status'] != 'PREVIEW' || data['binding'] != false ||
        data['month_start'] != month || data['currency'] != 'LKR' ||
        data['class_ids'] is! List || data['items'] is! List) {
      throw const FormatException('Invalid monthly billing preview');
    }
    final ids = (data['class_ids'] as List).cast<String>();
    if (ids.isEmpty || ids.length > 20) {
      throw const FormatException('Invalid batch class limit');
    }
    if (ids.toSet().length != ids.length ||
        ids.toSet().difference(selectedClassIds.toSet()).isNotEmpty ||
        selectedClassIds.toSet().difference(ids.toSet()).isNotEmpty) {
      throw const FormatException('Billing class selection changed');
    }
    int count(String field) {
      final n = data[field];
      if (n is! int || n < 0) {
        throw const FormatException('Invalid billing item counts');
      }
      return n;
    }
    final items = (data['items'] as List).map(BatchFeeItem.parse).toList();
    final ready = count('ready_count');
    final existing = count('existing_count');
    final skipped = count('skipped_count');
    final blocked = count('blocked_count');
    if (ready + existing + skipped + blocked != items.length ||
        ready != items.where((i) => i.status == 'READY').length ||
        existing != items.where((i) => i.status == 'EXISTING').length ||
        skipped != items.where((i) => i.status == 'SKIPPED').length ||
        blocked != items.where((i) => i.status == 'BLOCKED').length ||
        items.any((i) => !ids.contains(i.classId)) ||
        items.map((i) => '${i.classId}/${i.studentId}').toSet().length !=
            items.length || items.length > 200) {
      throw const FormatException('Billing preview totals are inconsistent');
    }
    final total = data['new_total']?.toString();
    if (total == null ||
        !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(total)) {
      throw const FormatException('Invalid new billing total');
    }
    return MonthlyBillingPreview(
      raw: data, instituteId: instituteId,
      classIds: List.unmodifiable(ids), month: month,
      items: List.unmodifiable(items), ready: ready, existing: existing,
      skipped: skipped, blocked: blocked, newTotal: total,
    );
  }
}

class BillingBatchIntent {
  BillingBatchIntent({
    required this.accountId, required this.instituteId,
    required this.membershipId, required this.requestId,
    required this.month, required this.classIds, required this.preview,
  });
  final String accountId, instituteId, membershipId, requestId, month;
  final List<String> classIds;
  final Map<String, dynamic> preview;

  Map<String, dynamic> toJson() => {
    'account_id': accountId, 'institute_id': instituteId,
    'membership_id': membershipId, 'request_id': requestId,
    'month': month, 'class_ids': classIds, 'preview': preview,
  };

  factory BillingBatchIntent.fromJson(Map<String, dynamic> json) {
    for (final field in [
      'account_id', 'institute_id', 'membership_id', 'request_id', 'month'
    ]) {
      if (json[field] is! String || (json[field] as String).isEmpty) {
        throw const FormatException('Invalid stored billing intent');
      }
    }
    if (!validBillingMonth(json['month'] as String) ||
        json['class_ids'] is! List || json['preview'] is! Map) {
      throw const FormatException('Invalid stored billing month or preview');
    }
    final classes = (json['class_ids'] as List).cast<String>();
    if (classes.isEmpty || classes.length > 20 ||
        classes.toSet().length != classes.length) {
      throw const FormatException('Invalid stored class selection');
    }
    MonthlyBillingPreview.parse(
      Map<String, dynamic>.from(json['preview'] as Map),
      instituteId: json['institute_id'] as String,
      selectedClassIds: classes, month: json['month'] as String);
    return BillingBatchIntent(
      accountId: json['account_id'] as String,
      instituteId: json['institute_id'] as String,
      membershipId: json['membership_id'] as String,
      requestId: json['request_id'] as String,
      month: json['month'] as String,
      classIds: List.unmodifiable(classes),
      preview: Map<String, dynamic>.from(json['preview'] as Map),
    );
  }
}

class BillingBatchResult {
  BillingBatchResult(this.created, this.existing, this.skipped);
  final int created, existing, skipped;
  factory BillingBatchResult.parse(Map<String, dynamic> data,
      BillingBatchIntent intent) {
    if (data['status'] != 'COMPLETED' ||
        data['request_id'] != intent.requestId ||
        data['currency'] != 'LKR' || data['items'] is! List) {
      throw const FormatException('Billing generation not confirmed');
    }
    int count(String name) {
      final n = data[name];
      if (n is! int || n < 0) {
        throw const FormatException('Invalid generation count');
      }
      return n;
    }
    final result = BillingBatchResult(
      count('created_count'), count('existing_count'),
      count('skipped_count'));
    final items = data['items'] as List;
    if (items.length != result.created + result.existing + result.skipped ||
        result.created + result.existing + result.skipped !=
            (intent.preview['items'] as List).length ||
        result.created != (intent.preview['ready_count'] as int) ||
        result.existing != (intent.preview['existing_count'] as int) ||
        result.skipped != (intent.preview['skipped_count'] as int)) {
      throw const FormatException('Billing generation totals mismatch');
    }
    return result;
  }
}

abstract class MonthlyBillingSource {
  Future<MonthlyBillingPreview> preview(String instituteId,
      List<String> classIds, String month);
  Future<BillingBatchResult> generate(BillingBatchIntent intent);
}

class MonthlyBillingRepository implements MonthlyBillingSource {
  MonthlyBillingRepository(this.client);
  final SupabaseClient client;

  Future<Map<String, dynamic>> _rpc(
      String name, Map<String, dynamic> params) async {
    final userId = client.auth.currentUser?.id;
    final session = client.auth.currentSession?.accessToken;
    if (userId == null || session == null) throw StateError('Sign-in required');
    final result = await client.rpc(name, params: params);
    if (userId != client.auth.currentUser?.id ||
        session != client.auth.currentSession?.accessToken) {
      throw StateError('Account changed during billing request');
    }
    if (result is! Map) {
      throw const FormatException('Unexpected billing service response');
    }
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<MonthlyBillingPreview> preview(String instituteId,
      List<String> classIds, String month) async {
    if (!validBillingMonth(month) || classIds.isEmpty ||
        classIds.length > 20 || classIds.toSet().length != classIds.length) {
      throw const FormatException('Choose 1–20 unique classes and current month');
    }
    final selected = List<String>.of(classIds)..sort();
    return MonthlyBillingPreview.parse(
      await _rpc('preview_monthly_fee_batch', {
        'target_institute_id': instituteId,
        'target_class_ids': selected, 'month_start': month,
      }), instituteId: instituteId, selectedClassIds: selected, month: month);
  }

  @override
  Future<BillingBatchResult> generate(BillingBatchIntent intent) async {
    if (client.auth.currentUser?.id != intent.accountId) {
      throw StateError('Billing account changed');
    }
    final data = await _rpc('generate_monthly_fee_batch', {
      'target_institute_id': intent.instituteId,
      'target_class_ids': intent.classIds,
      'month_start': intent.month,
      'target_request_id': intent.requestId,
      'confirmed_preview': intent.preview,
      'schedule_confirmed': true,
    });
    return BillingBatchResult.parse(data, intent);
  }
}

String billingBatchFailure(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') {
      return 'Only the institute owner can generate monthly obligations.';
    }
    if (error.code == '22023') {
      return 'Billing request rejected or preview changed. Preserve the '
          'pending request and reconcile with balances before retrying.';
    }
    if (error.code == 'PGRST202' || error.code == '42883') {
      return 'PAY-06 monthly billing service not available on this backend.';
    }
  }
  return 'Billing outcome is unknown. Keep the saved request ID and '
      'reconcile obligations before any deliberate retry.';
}
