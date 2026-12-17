import 'package:supabase_flutter/supabase_flutter.dart';

const cardReplaceReasons=['LOST','COMPROMISED','DAMAGED','DELIVERY_FAILED'];
const cardRevokeReasons=['LOST','COMPROMISED','ADMIN_CANCELLED'];

class ClassCard {
  const ClassCard({required this.id,required this.obligationId,required this.version,
    required this.status,required this.issuedAt,this.closedAt,this.reason,
    this.replacesCardId});
  final String id,obligationId,status,issuedAt;
  final int version;
  final String? closedAt,reason,replacesCardId;
  factory ClassCard.fromJson(Map<String,dynamic> x)=>ClassCard(
    id:x['card_id'] as String,obligationId:x['obligation_id'] as String,
    version:(x['version'] as num).toInt(),status:x['card_status'] as String,
    issuedAt:x['issued_at'] as String,closedAt:x['closed_at'] as String?,
    reason:x['close_reason'] as String?,replacesCardId:x['replaces_card_id'] as String?);
}
class CardHistoryPage{
  const CardHistoryPage(this.items,this.hasMore,this.nextVersion);
  final List<ClassCard> items;
  final bool hasMore;
  final int? nextVersion;
  factory CardHistoryPage.fromJson(Map<String,dynamic> x){
    final result=CardHistoryPage((x['items'] as List).map((i)=>ClassCard.fromJson(
      Map<String,dynamic>.from(i as Map))).toList(),
      x['has_more'] as bool,(x['next_before_version'] as num?)?.toInt());
    if(result.hasMore&&result.nextVersion==null)throw StateError('Card history cursor missing');
    return result;
  }
}
class CardActionResult {
  const CardActionResult(this.action,this.card,this.studentName,this.studentCode,
    this.className,this.teacherNames,this.paymentDate,this.periodStart,this.periodEnd,
    this.tokenAvailable);
  final String action;
  final ClassCard card;
  final String? studentName,studentCode,className,paymentDate,periodStart,periodEnd;
  final List<String> teacherNames;
  final bool tokenAvailable;
  factory CardActionResult.fromJson(Map<String,dynamic> x){
    final action=x['status'] as String;
    if(!['CREATED','EXISTING','REPLACED','REVOKED'].contains(action)){
      throw StateError('Unexpected card lifecycle result');
    }
    // One-time raw tokens must never be saved in logs, this model or local storage.
    final token=x['qr_token'];
    if(token!=null && (token is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(token))){
      throw StateError('Unexpected QR token format');
    }
    return CardActionResult(action,ClassCard.fromJson(x),
      x['student_name'] as String?,x['student_code'] as String?,
      x['class_name'] as String?,
      (x['teacher_names'] as List?)?.cast<String>()??const [],
      x['payment_completion_date'] as String?,x['period_start'] as String?,
      x['period_end'] as String?,token!=null);
  }
}
abstract class ClassCardSource{
  Future<CardHistoryPage> history(String institute,String obligation,{int? beforeVersion});
  Future<CardActionResult> issue(String institute,String obligation);
  Future<CardActionResult> change(String institute,String cardId,String operation,String reason);
}
class ClassCardRepository implements ClassCardSource{
  ClassCardRepository(this.client);
  final SupabaseClient client;
  String _actor()=>client.auth.currentUser?.id??(throw StateError('Sign in to manage cards'));
  Future<Map<String,dynamic>> _rpc(String name,Map<String,dynamic> params)async{
    final actor=_actor();
    final result=await client.rpc(name,params:params);
    if(_actor()!=actor)throw StateError('Account changed while requesting card');
    if(result is! Map)throw StateError('Unexpected card response');
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<CardHistoryPage> history(String institute,String obligation,{int? beforeVersion})async=>
    CardHistoryPage.fromJson(await _rpc('get_class_card_history',{
      'target_institute_id':institute,'target_obligation_id':obligation,
      'before_version':beforeVersion,'page_size':50,
    }));
  @override
  Future<CardActionResult> issue(String institute,String obligation)async=>
    CardActionResult.fromJson(await _rpc('issue_class_card',{
      'target_institute_id':institute,'target_obligation_id':obligation,
    }));
  @override
  Future<CardActionResult> change(String institute,String cardId,
      String operation,String reason)async{
    final valid=operation=='REPLACE'?cardReplaceReasons:
      operation=='REVOKE'?cardRevokeReasons:const <String>[];
    if(!valid.contains(reason))throw ArgumentError('Unsupported card operation/reason');
    return CardActionResult.fromJson(await _rpc('change_class_card',{
      'target_institute_id':institute,'target_card_id':cardId,
      'operation':operation,'reason_code':reason,
    }));
  }
}
String cardError(Object e){
  if(e is PostgrestException){
    if(e.code=='42501')return 'Card access denied; refresh institute permissions.';
    if(e.code=='22023')return 'Card ineligible, expired, changed or not found. Refresh history before retrying.';
  }
  return 'Unable to confirm card operation. Check history before trying again.';
}
