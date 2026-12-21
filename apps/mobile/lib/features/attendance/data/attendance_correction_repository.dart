import 'package:supabase_flutter/supabase_flutter.dart';

bool validCorrectionReason(String reason) {
  final clean = reason.trim();
  return clean.length >= 5 && clean.length <= 240 &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(reason);
}

class AttendanceCorrection {
  const AttendanceCorrection({
    required this.id, required this.attendanceId,
    required this.version, required this.fromStatus, required this.toStatus,
    required this.reason, required this.actorId, required this.correctedAt,
  });
  final String id, attendanceId, fromStatus, toStatus, reason, actorId,
      correctedAt;
  final int version;

  factory AttendanceCorrection.fromJson(Map<String, dynamic> data,
      {required String instituteId, required String attendanceId}) {
    if (data['id'] is! String || data['institute_id'] != instituteId ||
        data['attendance_id'] != attendanceId ||
        data['version'] is! int || (data['version'] as int) < 1 ||
        !const {'PRESENT', 'ABSENT'}.contains(data['from_status']) ||
        !const {'PRESENT', 'ABSENT'}.contains(data['to_status']) ||
        data['from_status'] == data['to_status'] ||
        data['reason'] is! String ||
        !validCorrectionReason(data['reason'] as String) ||
        data['corrected_by_membership_id'] is! String ||
        data['corrected_at'] is! String ||
        data.containsKey('request_id')) {
      throw const FormatException('Unexpected attendance correction');
    }
    return AttendanceCorrection(
      id: data['id'] as String,
      attendanceId: attendanceId, version: data['version'] as int,
      fromStatus: data['from_status'] as String,
      toStatus: data['to_status'] as String,
      reason: data['reason'] as String,
      actorId: data['corrected_by_membership_id'] as String,
      correctedAt: data['corrected_at'] as String,
    );
  }
}

class AttendanceCorrectionOutcome {
  const AttendanceCorrectionOutcome({
    required this.status, required this.created, this.correction,
    this.currentStatus, this.currentVersion,
  });
  final String status;
  final bool created;
  final AttendanceCorrection? correction;
  final String? currentStatus;
  final int? currentVersion;
  bool get acknowledged => status == 'CORRECTED' || status == 'EXISTING';

  factory AttendanceCorrectionOutcome.fromJson(Map<String, dynamic> data, {
    required String instituteId, required String attendanceId,
    required int expectedVersion, required String toStatus,
  }) {
    final status = data['status'];
    if (status is! String || data['created'] is! bool) {
      throw const FormatException('Unexpected correction outcome');
    }
    if (status == 'CORRECTED' || status == 'EXISTING') {
      if (data['created'] != (status == 'CORRECTED') ||
          data['correction'] is! Map) {
        throw const FormatException('Invalid correction acknowledgment');
      }
      final correction = AttendanceCorrection.fromJson(
        Map<String, dynamic>.from(data['correction'] as Map),
        instituteId: instituteId, attendanceId: attendanceId);
      if (correction.version != expectedVersion + 1 ||
          correction.toStatus != toStatus) {
        throw const FormatException('Correction acknowledgment does not match intent');
      }
      return AttendanceCorrectionOutcome(
        status: status, created: status == 'CORRECTED',
        correction: correction);
    }
    if (!const {'VERSION_CHANGED', 'NO_CHANGE', 'PAYMENT_REQUIRED',
      'ATTENDANCE_NOT_FOUND', 'SESSION_NOT_FINALIZED'}.contains(status) ||
        data['created'] != false) {
      throw const FormatException('Unrecognized correction rejection');
    }
    if (status == 'VERSION_CHANGED' || status == 'NO_CHANGE') {
      if (data['current_version'] is! int ||
          (data['current_version'] as int) < 0 ||
          !const {'PRESENT', 'ABSENT'}.contains(data['current_status']) ||
          data.keys.toSet().difference({'status', 'created',
            'current_version', 'current_status'}).isNotEmpty) {
        throw const FormatException('Invalid correction conflict data');
      }
      return AttendanceCorrectionOutcome(
        status: status, created: false,
        currentVersion: data['current_version'] as int,
        currentStatus: data['current_status'] as String);
    }
    if (data.keys.toSet().difference({'status', 'created'}).isNotEmpty) {
      throw const FormatException('Private data returned on correction rejection');
    }
    return AttendanceCorrectionOutcome(status: status, created: false);
  }
}

class AttendanceCorrectionHistory {
  const AttendanceCorrectionHistory({
    required this.items, required this.hasMore, this.nextBeforeVersion,
  });
  final List<AttendanceCorrection> items;
  final bool hasMore;
  final int? nextBeforeVersion;

  factory AttendanceCorrectionHistory.fromJson(Map<String, dynamic> data, {
    required String instituteId, required String attendanceId,
    int? beforeVersion,
  }) {
    if (data['attendance_id'] != attendanceId ||
        data['items'] is! List || data['has_more'] is! bool) {
      throw const FormatException('Invalid attendance history');
    }
    final hasMore = data['has_more'] as bool;
    final next = data['next_before_version'];
    if (hasMore != (next != null) ||
        (next != null && (next is! int || next < 1))) {
      throw const FormatException('Invalid correction history cursor');
    }
    final items = (data['items'] as List).map((raw) {
      if (raw is! Map) {
        throw const FormatException('Invalid correction history item');
      }
      return AttendanceCorrection.fromJson(Map<String, dynamic>.from(raw),
        instituteId: instituteId, attendanceId: attendanceId);
    }).toList(growable: false);
    for (var i = 0; i < items.length; i++) {
      if (beforeVersion != null && items[i].version >= beforeVersion) {
        throw const FormatException('Incorrect correction history page');
      }
      if (i > 0 && items[i].version >= items[i - 1].version) {
        throw const FormatException('Correction history is not ordered');
      }
    }
    if (hasMore && (items.isEmpty || items.last.version != next)) {
      throw const FormatException('Incorrect correction history cursor');
    }
    return AttendanceCorrectionHistory(
      items: items, hasMore: hasMore, nextBeforeVersion: next as int?);
  }
}

class CorrectionIntent {
  const CorrectionIntent({
    required this.requestId, required this.accountId,
    required this.instituteId, required this.classId,
    required this.sessionId, required this.attendanceId,
    required this.expectedVersion, required this.correctedStatus,
    required this.reason,
  });
  final String requestId, accountId, instituteId, classId, sessionId,
      attendanceId, correctedStatus, reason;
  final int expectedVersion;

  Map<String, dynamic> toJson() => {
    'request_id': requestId, 'account_id': accountId,
    'institute_id': instituteId, 'class_id': classId,
    'session_id': sessionId, 'attendance_id': attendanceId,
    'expected_version': expectedVersion,
    'corrected_status': correctedStatus, 'correction_reason': reason,
  };
  factory CorrectionIntent.fromJson(Map<String, dynamic> json) {
    if (json['request_id'] is! String || json['account_id'] is! String ||
        json['institute_id'] is! String || json['class_id'] is! String ||
        json['session_id'] is! String || json['attendance_id'] is! String ||
        json['expected_version'] is! int ||
        (json['expected_version'] as int) < 0 ||
        !const {'PRESENT', 'ABSENT'}.contains(json['corrected_status']) ||
        json['correction_reason'] is! String ||
        !validCorrectionReason(json['correction_reason'] as String)) {
      throw const FormatException('Invalid persisted correction intent');
    }
    return CorrectionIntent(
      requestId: json['request_id'] as String,
      accountId: json['account_id'] as String,
      instituteId: json['institute_id'] as String,
      classId: json['class_id'] as String,
      sessionId: json['session_id'] as String,
      attendanceId: json['attendance_id'] as String,
      expectedVersion: json['expected_version'] as int,
      correctedStatus: json['corrected_status'] as String,
      reason: json['correction_reason'] as String,
    );
  }
}

abstract class AttendanceCorrectionSource {
  Future<AttendanceCorrectionOutcome> correct(CorrectionIntent intent);
  Future<AttendanceCorrectionHistory> history(
    String instituteId, String classId, String sessionId,
    String attendanceId, {int? beforeVersion, int pageSize = 50});
}

class AttendanceCorrectionRepository implements AttendanceCorrectionSource {
  AttendanceCorrectionRepository(this.client);
  final SupabaseClient client;

  Future<Map<String, dynamic>> _call(String name,
      Map<String, dynamic> params) async {
    final userId = client.auth.currentUser?.id;
    final token = client.auth.currentSession?.accessToken;
    if (userId == null || token == null) throw StateError('Sign-in required');
    final data = await client.rpc(name, params: params);
    if (client.auth.currentUser?.id != userId ||
        client.auth.currentSession?.accessToken != token) {
      throw StateError('Account changed during correction request');
    }
    if (data is! Map) {
      throw const FormatException('Unexpected correction response');
    }
    return Map<String, dynamic>.from(data);
  }

  @override
  Future<AttendanceCorrectionOutcome> correct(CorrectionIntent intent) async {
    if (client.auth.currentUser?.id != intent.accountId ||
        !validCorrectionReason(intent.reason) ||
        intent.expectedVersion < 0 ||
        !const {'PRESENT', 'ABSENT'}.contains(intent.correctedStatus)) {
      throw StateError('Invalid correction intent or account');
    }
    final data = await _call('correct_session_attendance', {
      'target_institute_id': intent.instituteId,
      'target_class_id': intent.classId,
      'target_session_id': intent.sessionId,
      'target_attendance_id': intent.attendanceId,
      'request_id': intent.requestId,
      'expected_version': intent.expectedVersion,
      'corrected_status': intent.correctedStatus,
      'correction_reason': intent.reason.trim(),
    });
    return AttendanceCorrectionOutcome.fromJson(data,
      instituteId: intent.instituteId, attendanceId: intent.attendanceId,
      expectedVersion: intent.expectedVersion,
      toStatus: intent.correctedStatus);
  }

  @override
  Future<AttendanceCorrectionHistory> history(
      String instituteId, String classId, String sessionId,
      String attendanceId, {int? beforeVersion, int pageSize = 50}) async {
    if (pageSize < 1 || pageSize > 100 ||
        (beforeVersion != null && beforeVersion < 1)) {
      throw const FormatException('Invalid correction history filter');
    }
    return AttendanceCorrectionHistory.fromJson(
      await _call('list_attendance_corrections', {
        'target_institute_id': instituteId,
        'target_class_id': classId,
        'target_session_id': sessionId,
        'target_attendance_id': attendanceId,
        'before_version': beforeVersion,
        'page_size': pageSize,
      }), instituteId: instituteId, attendanceId: attendanceId,
      beforeVersion: beforeVersion);
  }
}

String correctionOutcomeMessage(AttendanceCorrectionOutcome result) {
  switch (result.status) {
    case 'CORRECTED': return 'Attendance correction saved and audited.';
    case 'EXISTING': return 'Previous correction request was found. Refresh current register.';
    case 'VERSION_CHANGED': return 'Attendance changed. Refresh and review the latest version.';
    case 'NO_CHANGE': return 'Status is already selected. No correction was created.';
    case 'PAYMENT_REQUIRED': return 'Historical paid coverage at closure is required for Present.';
    case 'SESSION_NOT_FINALIZED': return 'Only protected finalized sessions support corrections.';
    case 'ATTENDANCE_NOT_FOUND': return 'Attendance record not found in selected session.';
    default: return 'Correction was not confirmed.';
  }
}

String correctionErrorMessage(Object error) {
  if (error is PostgrestException) {
    if (error.code == '42501') return 'Attendance permission denied.';
    if (error.code == '22023' && error.details is String) {
      final detail = error.details as String;
      if (detail.contains('CORRECTION_REQUEST_CONFLICT')) {
        return 'Request key conflict. Do not retry with altered details.';
      }
      if (detail.contains('INVALID_ATTENDANCE_CORRECTION')) {
        return 'Invalid correction details. Refresh and review.';
      }
    }
  }
  return 'Correction outcome unknown. Preserve the request and reconcile '
      'with the register/history before retrying.';
}
