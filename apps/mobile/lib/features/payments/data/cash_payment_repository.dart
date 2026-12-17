import 'package:supabase_flutter/supabase_flutter.dart';
import 'fee_obligation_repository.dart';

int cashCents(Object amount) {
  final parts=lkrAmount(amount).split('.');
  if(parts[0].startsWith('-')){throw const FormatException('Negative amount');}
  final cents=int.parse(parts[0])*100+int.parse(parts[1]);
  if(cents<=0||cents>99999999999999){throw const FormatException('Invalid cash amount');}
  return cents;
}
String centsString(int value){
  if(value<=0||value>99999999999999){throw const FormatException('Invalid cash amount');}
  return '${value~/100}.${(value%100).toString().padLeft(2,'0')}';
}
String? normalizeCashReference(String? value){
  final text=value?.trim();
  if(text==null||text.isEmpty){return null;}
  if(text.length>120||RegExp(r'[\x00-\x1F\x7F]').hasMatch(text)){
    throw const FormatException('Invalid reference (maximum 120 printable characters)');
  }
  return text;
}
List<String> sortedCashIds(Iterable<String> ids){
  final original=ids.toList(),sorted=ids.toSet().toList()..sort();
  if(sorted.isEmpty||sorted.length>50||sorted.length!=original.length){
    throw const FormatException('Choose 1–50 distinct obligations');
  }
  return List.unmodifiable(sorted);
}

class CashQuoteItem{
  const CashQuoteItem(this.id,this.classId,this.periodStart,this.periodEnd,this.amount);
  final String id,classId,periodStart,periodEnd,amount;
  factory CashQuoteItem.parse(Map<String,dynamic> row)=>CashQuoteItem(
    row['obligation_id'] as String,row['class_id'] as String,
    row['period_start'] as String,row['period_end'] as String,lkrAmount(row['amount']));
}
class CashQuote {
  const CashQuote(this.studentId,this.totalCents,this.items);
  final String studentId;
  final int totalCents;
  final List<CashQuoteItem> items;
  factory CashQuote.parse(Map<String,dynamic> row){
    if(row['status']!='READY'||row['binding']!=false||row['currency']!='LKR'){
      throw StateError('Invalid payment quote');
    }
    final items=(row['items'] as List).map((v)=>
      CashQuoteItem.parse(Map<String,dynamic>.from(v as Map))).toList();
    final total=cashCents(row['total_amount']);
    if(items.length!=(row['obligation_count'] as num).toInt()||
      items.isEmpty||items.length>50||
      items.fold<int>(0,(sum,x)=>sum+cashCents(x.amount))!=total){
      throw StateError('Payment quote totals disagree');
    }
    return CashQuote(row['student_id'] as String,total,List.unmodifiable(items));
  }
}
class CashReceipt{
  const CashReceipt(this.status,this.transactionId,this.receiptNumber,this.amount);
  final String status,transactionId,receiptNumber,amount;
  factory CashReceipt.parse(Map<String,dynamic> row,{required bool recovery}){
    final status=row['status'] as String?;
    if(recovery?status!='COMMITTED':(status!='CREATED'&&status!='EXISTING')){
      throw StateError('Transaction not confirmed');
    }
    final tx=Map<String,dynamic>.from(row['transaction'] as Map);
    final allocations=row['allocations'];
    if(allocations is! List||allocations.isEmpty){throw StateError('Missing payment allocations');}
    return CashReceipt(status!,tx['id'] as String,tx['receipt_number'] as String,
      lkrAmount(tx['amount']));
  }
}
enum CashIntentStatus{prepared,submitted,unknown,recovering,confirmed}
class CashIntent {
  const CashIntent({required this.accountId,required this.instituteId,
    required this.collectorId,required this.studentId,required this.obligationIds,
    required this.requestId,required this.amountCents,required this.reference,
    required this.status,this.receiptNumber});
  final String accountId,instituteId,collectorId,studentId,requestId;
  final List<String> obligationIds;
  final int amountCents;
  final String? reference,receiptNumber;
  final CashIntentStatus status;
  CashIntent copy({CashIntentStatus? status,String? receiptNumber})=>CashIntent(
    accountId:accountId,instituteId:instituteId,collectorId:collectorId,
    studentId:studentId,obligationIds:obligationIds,requestId:requestId,
    amountCents:amountCents,reference:reference,status:status??this.status,
    receiptNumber:receiptNumber??this.receiptNumber);
  Map<String,dynamic> toJson()=>{'account_id':accountId,'institute_id':instituteId,
    'collector_id':collectorId,'student_id':studentId,'obligation_ids':obligationIds,
    'request_id':requestId,'amount_cents':amountCents,'reference':reference,
    'status':status.name,'receipt_number':receiptNumber};
  factory CashIntent.fromJson(Map<String,dynamic> row)=>CashIntent(
    accountId:row['account_id'] as String,instituteId:row['institute_id'] as String,
    collectorId:row['collector_id'] as String,studentId:row['student_id'] as String,
    obligationIds:sortedCashIds((row['obligation_ids'] as List).cast<String>()),
    requestId:row['request_id'] as String,amountCents:(row['amount_cents'] as num).toInt(),
    reference:normalizeCashReference(row['reference'] as String?),
    status:CashIntentStatus.values.byName(row['status'] as String),
    receiptNumber:row['receipt_number'] as String?);
}
abstract class CashPaymentSource{
  Future<CashQuote> quote(String institute,String student,List<String> ids);
  Future<CashReceipt> record(CashIntent intent);
  Future<CashReceipt?> recover(CashIntent intent);
}
class CashPaymentRepository implements CashPaymentSource{
  CashPaymentRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));
  Future<Map<String,dynamic>> _rpc(String name,Map<String,dynamic> args)async{
    final user=_user();
    final result=await client.rpc(name,params:args);
    if(_user()!=user){throw StateError('Session changed; reconcile original intent');}
    if(result is! Map){throw StateError('Unexpected payment response');}
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<CashQuote> quote(String institute,String student,List<String> ids)async{
    final selected=sortedCashIds(ids);
    final quote=CashQuote.parse(await _rpc('preview_cash_payment',{
      'target_institute_id':institute,'target_student_id':student,'obligation_ids':selected}));
    if(quote.studentId!=student||
      quote.items.map((e)=>e.id).toSet().difference(selected.toSet()).isNotEmpty||
      quote.items.length!=selected.length){throw StateError('Quote identity mismatch');}
    return quote;
  }
  Map<String,dynamic> _payload(CashIntent intent)=> {
    'target_institute_id':intent.instituteId,'target_student_id':intent.studentId,
    'obligation_ids':intent.obligationIds,'request_id':intent.requestId,
    'confirmed_amount':centsString(intent.amountCents),
    'payment_reference':intent.reference,
  };
  @override
  Future<CashReceipt> record(CashIntent intent)async=>
    CashReceipt.parse(await _rpc('record_cash_payment',_payload(intent)),recovery:false);
  @override
  Future<CashReceipt?> recover(CashIntent intent)async{
    final result=await _rpc('recover_cash_payment',_payload(intent));
    if(result['status']=='NOT_FOUND'){
      if(result['transaction']!=null||(result['allocations'] as List?)?.isNotEmpty==true){
        throw StateError('Invalid recovery response');
      }
      return null;
    }
    return CashReceipt.parse(result,recovery:true);
  }
}
String cashPaymentError(Object e){
  if(e is PostgrestException){
    if(e.code=='42501'){return 'Payment permission/session denied. Retain the original intent for authorized reconciliation.';}
    if(e.code=='23505'){return 'An obligation was already settled. Reconcile history before any further collection.';}
    if(e.code=='23514'){return 'Payment allocation failed. Recover the original intent.';}
    if(e.code=='22023'){
      if((e.details?.toString()??'').contains('PAYMENT_REQUEST_CONFLICT')){
        return 'Request UUID conflict. Stop and reconcile with an administrator.';
      }
      return 'Payment selection/amount conflict. Keep the original intent for reconciliation.';
    }
  }
  return 'Payment outcome uncertain. Recover the original intent without collecting cash again.';
}
