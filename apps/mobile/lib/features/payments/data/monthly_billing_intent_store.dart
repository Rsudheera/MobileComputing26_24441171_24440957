import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'monthly_billing_repository.dart';

abstract class MonthlyBillingIntentStore {
  Future<BillingBatchIntent?> read(
      String accountId, String instituteId, String membershipId);
  Future<void> write(BillingBatchIntent intent);
  Future<void> clear(
      String accountId, String instituteId, String membershipId);
}

class SecureMonthlyBillingIntentStore implements MonthlyBillingIntentStore {
  SecureMonthlyBillingIntentStore({FlutterSecureStorage? storage})
      : storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage storage;

  String _key(String account, String institute, String membership) =>
      'monthly_billing_v1_${account}_${institute}_$membership';

  @override
  Future<BillingBatchIntent?> read(
      String accountId, String instituteId, String membershipId) async {
    final saved = await storage.read(
      key: _key(accountId, instituteId, membershipId));
    if (saved == null) return null;
    final data = jsonDecode(saved);
    if (data is! Map) {
      throw const FormatException('Unrecognized monthly billing intent');
    }
    final intent = BillingBatchIntent.fromJson(
      Map<String, dynamic>.from(data));
    if (intent.accountId != accountId ||
        intent.instituteId != instituteId ||
        intent.membershipId != membershipId) {
      throw StateError('Monthly billing intent belongs to another context');
    }
    return intent;
  }

  @override
  Future<void> write(BillingBatchIntent intent) =>
      storage.write(
        key: _key(intent.accountId, intent.instituteId, intent.membershipId),
        value: jsonEncode(intent.toJson()),
      );

  @override
  Future<void> clear(
      String accountId, String instituteId, String membershipId) =>
      storage.delete(key: _key(accountId, instituteId, membershipId));
}
