import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'cash_payment_repository.dart';

abstract class CashIntentStore {
  Future<CashIntent?> read(String accountId,String instituteId,String collectorId);
  Future<void> write(CashIntent intent);
  Future<void> clear(String accountId,String instituteId,String collectorId);
}
class SecureCashIntentStore implements CashIntentStore {
  SecureCashIntentStore({FlutterSecureStorage? storage}):
    storage=storage??const FlutterSecureStorage();
  final FlutterSecureStorage storage;
  String _key(String user,String institute,String membership)=>
    'cash_intent_v1_${user}_${institute}_${membership}';
  @override
  Future<CashIntent?> read(String user,String institute,String membership)async{
    final json=await storage.read(key:_key(user,institute,membership));
    if(json==null){return null;}
    final intent=CashIntent.fromJson(Map<String,dynamic>.from(jsonDecode(json) as Map));
    if(intent.accountId!=user||intent.instituteId!=institute||
        intent.collectorId!=membership){
      throw StateError('Payment intent scope mismatch');
    }
    return intent;
  }
  @override
  Future<void> write(CashIntent intent)=>storage.write(
    key:_key(intent.accountId,intent.instituteId,intent.collectorId),
    value:jsonEncode(intent.toJson()));
  @override
  Future<void> clear(String user,String institute,String membership)=>
    storage.delete(key:_key(user,institute,membership));
}
