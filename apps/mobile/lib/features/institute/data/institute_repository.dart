import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class InstituteRegistrationFailure implements Exception {
  const InstituteRegistrationFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class InstituteRegistration {
  const InstituteRegistration({
    required this.name,
    required this.contactPerson,
    required this.email,
    required this.phone,
    required this.address,
    this.timezone = 'Asia/Colombo',
  });

  final String name;
  final String contactPerson;
  final String email;
  final String phone;
  final String address;
  final String timezone;

  Map<String, dynamic> toRpcParams() => {
    'institute_name': name.trim(),
    'contact_person': contactPerson.trim(),
    'contact_email': email.trim().toLowerCase(),
    'contact_phone': phone.trim(),
    'institute_address': address.trim(),
    'institute_timezone': timezone.trim(),
    'terms_accepted': true,
  };
}

class InstituteRepository {
  InstituteRepository(this._client, {FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final SupabaseClient _client;
  final FlutterSecureStorage _storage;

  Future<List<Map<String, dynamic>>> listInstitutes() async {
    if (_client.auth.currentUser == null) {
      throw const InstituteRegistrationFailure('Please log in.');
    }
    try {
      final rows = await _client.from('institutes')
          .select('id,institute_code,name,timezone,status')
          .eq('status', 'ACTIVE');
      return List<Map<String, dynamic>>.from(rows);
    } on PostgrestException {
      throw const InstituteRegistrationFailure(
        'Unable to load institutes. Check your connection or contact support.',
      );
    }
  }

  Future<Map<String, dynamic>> register(InstituteRegistration form) async {
    final user = _client.auth.currentUser;
    final session = _client.auth.currentSession;
    if (user == null || session == null) {
      throw const InstituteRegistrationFailure('Sign in before registering an institute.');
    }
    if (user.emailConfirmedAt == null) {
      throw const InstituteRegistrationFailure('Verify your email before registering.');
    }
    if ((user.email ?? '').trim().toLowerCase() != form.email.trim().toLowerCase()) {
      throw const InstituteRegistrationFailure('Contact email must match your verified sign-in email.');
    }
    final payload = form.toRpcParams();
    final storageKey = 'pending_institute_registration_${user.id}';
    final serialized = jsonEncode(payload);
    try {
      String requestId;
      final previous = await _storage.read(key: storageKey);
      if (previous == null) {
        requestId = const Uuid().v4();
        await _storage.write(
          key: storageKey,
          value: jsonEncode({'request_id': requestId, 'payload': serialized}),
        );
      } else {
        final request = jsonDecode(previous) as Map<String, dynamic>;
        if (request['payload'] != serialized) {
          throw const InstituteRegistrationFailure(
            'A previous registration may still be processing. Retry with the same details, or contact support to verify its outcome.',
          );
        }
        requestId = request['request_id'] as String;
      }
      if (_client.auth.currentUser?.id != user.id) {
        throw const InstituteRegistrationFailure('Your session changed. Sign in again.');
      }
      final value = await _client.rpc('register_institute', params: {
        'request_id': requestId,
        ...payload,
      });
      final result = Map<String, dynamic>.from(value as Map);
      if (result['status'] != 'ACTIVE' || result['institute_id'] == null) {
        throw const InstituteRegistrationFailure('Unexpected registration response.');
      }
      await _storage.delete(key: storageKey);
      return result;
    } on PostgrestException catch (e) {
      final message = switch (e.code) {
        '42501' => 'Access denied. Confirm your email and sign in again.',
        '22023' => 'Invalid institute details or request conflict. Check your details.',
        _ => 'Registration could not be confirmed. Retry using the same details.',
      };
      throw InstituteRegistrationFailure(message);
    } on InstituteRegistrationFailure {
      rethrow;
    } catch (_) {
      throw const InstituteRegistrationFailure(
        'Registration status is unknown. Retry with the same details.',
      );
    }
  }
}
