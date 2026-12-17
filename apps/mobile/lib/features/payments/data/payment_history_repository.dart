import 'package:supabase_flutter/supabase_flutter.dart';
import 'fee_obligation_repository.dart';

bool validHistoryRange(String from, String to) {
  try {
    if (!RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(from) ||
        !RegExp(r'^\d{4}-\d\d-\d\d
    final a=DateTime.parse(from), b=DateTime.parse(to);
    return a.toIso8601String().startsWith(from) &&
        b.toIso8601String().startsWith(to) &&
        !a.isBefore(DateTime(2000)) && !b.isAfter(DateTime(2100,1,1)) &&
        b.difference(a).inDays>=1 && b.difference(a).inDays<=366;
  } catch (_) { return false; }
}
String historyDate(DateTime day) =>
  '${day.year.toString().padLeft(4,'0')}-${day.month.toString().padLeft(2,'0')}-${day.day.toString().padLeft(2,'0')}';

class PaymentHistoryQuery {
  const PaymentHistoryQuery({required this.from, required this.to,
    this.studentId,this.collectorId});
  final String from,to;
  final String? studentId,collectorId;
}
class PaymentHistoryItem {
  const PaymentHistoryItem({required this.id,required this.receipt,
    required this.studentId,required this.studentCode,required this.studentName,
    required this.collectorId,required this.amount,required this.collectedAt,
    required this.method,required this.allocationCount,this.reference});
  final String id,receipt,studentId,studentCode,studentName,collectorId;
  final String amount,collectedAt,method;
  final String? reference;
  final int allocationCount;
  factory PaymentHistoryItem.fromJson(Map<String,dynamic> x) {
    if(x['currency']!='LKR'||x['method']!='CASH') {
      throw StateError('Unexpected transaction currency/method');
    }
    return PaymentHistoryItem(
      id:x['id'] as String,receipt:x['receipt_number'] as String,
      studentId:x['student_id'] as String,
      studentCode:x['student_code'] as String,studentName:x['student_name'] as String,
      collectorId:x['collected_by_membership_id'] as String,
      amount:lkrAmount(x['amount']),collectedAt:x['collected_at'] as String,
      method:x['method'] as String,allocationCount:(x['allocation_count'] as num).toInt(),
      reference:x['external_reference'] as String?);
  }
}
class PaymentHistoryPage {
  const PaymentHistoryPage({required this.items,required this.count,
    required this.total,required this.timezone,required this.hasMore,
    this.afterCollectedAt,this.afterId});
  final List<PaymentHistoryItem> items;
  final int count;
  final String total,timezone;
  final bool hasMore;
  final String? afterCollectedAt,afterId;
  factory PaymentHistoryPage.fromJson(Map<String,dynamic> x) {
    if(x['currency']!='LKR')throw StateError('Unexpected history currency');
    final summary=Map<String,dynamic>.from(x['summary'] as Map);
    final cursor=x['next_cursor'];
    final next=cursor is Map?Map<String,dynamic>.from(cursor):<String,dynamic>{};
    final result=PaymentHistoryPage(
      items:(x['items'] as List).map((v)=>PaymentHistoryItem.fromJson(Map<String,dynamic>.from(v as Map))).toList(),
      count:(summary['transaction_count'] as num).toInt(),
      total:lkrAmount(summary['collected_total']),timezone:x['timezone'] as String,
      hasMore:x['has_more'] as bool,
      afterCollectedAt:next['after_collected_at'] as String?,
      afterId:next['after_id'] as String?);
    if(result.hasMore && (result.afterCollectedAt==null||result.afterId==null)) {
      throw StateError('Incomplete history cursor');
    }
    return result;
  }
}
class ReceiptAllocation {
  const ReceiptAllocation({required this.className,required this.classCode,
    required this.periodStart,required this.periodEnd,required this.amount});
  final String className,classCode,periodStart,periodEnd,amount;
  factory ReceiptAllocation.fromJson(Map<String,dynamic> x)=>ReceiptAllocation(
    className:x['class_name'] as String,classCode:x['class_code'] as String,
    periodStart:x['period_start'] as String,periodEnd:x['period_end'] as String,
    amount:lkrAmount(x['amount']));
}
class PaymentDetails {
  const PaymentDetails({required this.transactionId,required this.receipt,
    required this.studentName,required this.studentCode,required this.amount,
    required this.collectedAt,required this.timezone,required this.allocations});
  final String transactionId,receipt,studentName,studentCode,amount,collectedAt,timezone;
  final List<ReceiptAllocation> allocations;
  factory PaymentDetails.fromJson(Map<String,dynamic> x) {
    final tx=Map<String,dynamic>.from(x['transaction'] as Map);
    final student=Map<String,dynamic>.from(x['student'] as Map);
    if(tx['currency']!='LKR'||tx['method']!='CASH')throw StateError('Unexpected receipt currency/method');
    final lines=(x['allocations'] as List).map((v)=>ReceiptAllocation.fromJson(Map<String,dynamic>.from(v as Map))).toList();
    // Exact decimal check without floating point: integer minor units only.
    int cents(String text){final parts=text.split('.');return int.parse(parts[0])*100+int.parse(parts[1]);}
    final amount=lkrAmount(tx['amount']);
    if(lines.isEmpty||lines.fold<int>(0,(sum,v)=>sum+cents(v.amount))!=cents(amount)){
      throw StateError('Receipt allocations do not match the transaction');
    }
    return PaymentDetails(transactionId:tx['id'] as String,
      receipt:tx['receipt_number'] as String,studentName:student['student_name'] as String,
      studentCode:student['student_code'] as String,amount:amount,
      collectedAt:tx['collected_at'] as String,timezone:x['timezone'] as String,
      allocations:List.unmodifiable(lines));
  }
}
abstract class PaymentHistorySource {
  Future<PaymentHistoryPage> list(String institute,PaymentHistoryQuery query,
    {String? afterCollectedAt,String? afterId});
  Future<PaymentDetails> details(String institute,String transactionId);
}
class PaymentHistoryRepository implements PaymentHistorySource {
  PaymentHistoryRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));
  Future<Map<String,dynamic>> _rpc(String name,Map<String,dynamic> args)async {
    final user=_user();
    final result=await client.rpc(name,params:args);
    if(_user()!=user)throw StateError('Session changed; discard payment history');
    if(result is! Map)throw StateError('Unexpected history response');
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<PaymentHistoryPage> list(String institute,PaymentHistoryQuery query,
      {String? afterCollectedAt,String? afterId})async {
    if(!validHistoryRange(query.from,query.to))throw ArgumentError('Choose 1–366 calendar days.');
    if((afterCollectedAt==null)!=(afterId==null))throw ArgumentError('Both history cursors required');
    return PaymentHistoryPage.fromJson(await _rpc('list_payment_transactions',{
      'target_institute_id':institute,'from_date':query.from,'to_date_exclusive':query.to,
      'target_student_id':query.studentId,'target_collector_membership_id':query.collectorId,
      'page_size':50,'after_collected_at':afterCollectedAt,'after_id':afterId,
    }));
  }
  @override
  Future<PaymentDetails> details(String institute,String transactionId)async=>
    PaymentDetails.fromJson(await _rpc('get_payment_details',{
      'target_institute_id':institute,'target_transaction_id':transactionId,
      'target_receipt_number':null,
    }));
}
String paymentHistoryError(Object error) {
  if(error is PostgrestException) {
    if(error.code=='42501')return 'Payment history access denied; refresh your permissions.';
    if(error.code=='22023')return 'Invalid date, cursor or receipt selection; refresh the history.';
  }
  if(error is ArgumentError)return error.message.toString();
  return 'Unable to load payment history. Check your connection and retry.';
}
).hasMatch(to)) { return false; }
    final a=DateTime.parse(from), b=DateTime.parse(to);
    return a.toIso8601String().startsWith(from) &&
        b.toIso8601String().startsWith(to) &&
        !a.isBefore(DateTime(2000)) && !b.isAfter(DateTime(2100,1,1)) &&
        b.difference(a).inDays>=1 && b.difference(a).inDays<=366;
  } catch (_) { return false; }
}
String historyDate(DateTime day) =>
  '${day.year.toString().padLeft(4,'0')}-${day.month.toString().padLeft(2,'0')}-${day.day.toString().padLeft(2,'0')}';

class PaymentHistoryQuery {
  const PaymentHistoryQuery({required this.from, required this.to,
    this.studentId,this.collectorId});
  final String from,to;
  final String? studentId,collectorId;
}
class PaymentHistoryItem {
  const PaymentHistoryItem({required this.id,required this.receipt,
    required this.studentId,required this.studentCode,required this.studentName,
    required this.collectorId,required this.amount,required this.collectedAt,
    required this.method,required this.allocationCount,this.reference});
  final String id,receipt,studentId,studentCode,studentName,collectorId;
  final String amount,collectedAt,method;
  final String? reference;
  final int allocationCount;
  factory PaymentHistoryItem.fromJson(Map<String,dynamic> x) {
    if(x['currency']!='LKR'||x['method']!='CASH') {
      throw StateError('Unexpected transaction currency/method');
    }
    return PaymentHistoryItem(
      id:x['id'] as String,receipt:x['receipt_number'] as String,
      studentId:x['student_id'] as String,
      studentCode:x['student_code'] as String,studentName:x['student_name'] as String,
      collectorId:x['collected_by_membership_id'] as String,
      amount:lkrAmount(x['amount']),collectedAt:x['collected_at'] as String,
      method:x['method'] as String,allocationCount:(x['allocation_count'] as num).toInt(),
      reference:x['external_reference'] as String?);
  }
}
class PaymentHistoryPage {
  const PaymentHistoryPage({required this.items,required this.count,
    required this.total,required this.timezone,required this.hasMore,
    this.afterCollectedAt,this.afterId});
  final List<PaymentHistoryItem> items;
  final int count;
  final String total,timezone;
  final bool hasMore;
  final String? afterCollectedAt,afterId;
  factory PaymentHistoryPage.fromJson(Map<String,dynamic> x) {
    if(x['currency']!='LKR')throw StateError('Unexpected history currency');
    final summary=Map<String,dynamic>.from(x['summary'] as Map);
    final cursor=x['next_cursor'];
    final next=cursor is Map?Map<String,dynamic>.from(cursor):<String,dynamic>{};
    final result=PaymentHistoryPage(
      items:(x['items'] as List).map((v)=>PaymentHistoryItem.fromJson(Map<String,dynamic>.from(v as Map))).toList(),
      count:(summary['transaction_count'] as num).toInt(),
      total:lkrAmount(summary['collected_total']),timezone:x['timezone'] as String,
      hasMore:x['has_more'] as bool,
      afterCollectedAt:next['after_collected_at'] as String?,
      afterId:next['after_id'] as String?);
    if(result.hasMore && (result.afterCollectedAt==null||result.afterId==null)) {
      throw StateError('Incomplete history cursor');
    }
    return result;
  }
}
class ReceiptAllocation {
  const ReceiptAllocation({required this.className,required this.classCode,
    required this.periodStart,required this.periodEnd,required this.amount});
  final String className,classCode,periodStart,periodEnd,amount;
  factory ReceiptAllocation.fromJson(Map<String,dynamic> x)=>ReceiptAllocation(
    className:x['class_name'] as String,classCode:x['class_code'] as String,
    periodStart:x['period_start'] as String,periodEnd:x['period_end'] as String,
    amount:lkrAmount(x['amount']));
}
class PaymentDetails {
  const PaymentDetails({required this.transactionId,required this.receipt,
    required this.studentName,required this.studentCode,required this.amount,
    required this.collectedAt,required this.timezone,required this.allocations});
  final String transactionId,receipt,studentName,studentCode,amount,collectedAt,timezone;
  final List<ReceiptAllocation> allocations;
  factory PaymentDetails.fromJson(Map<String,dynamic> x) {
    final tx=Map<String,dynamic>.from(x['transaction'] as Map);
    final student=Map<String,dynamic>.from(x['student'] as Map);
    if(tx['currency']!='LKR'||tx['method']!='CASH')throw StateError('Unexpected receipt currency/method');
    final lines=(x['allocations'] as List).map((v)=>ReceiptAllocation.fromJson(Map<String,dynamic>.from(v as Map))).toList();
    // Exact decimal check without floating point: integer minor units only.
    int cents(String text){final parts=text.split('.');return int.parse(parts[0])*100+int.parse(parts[1]);}
    final amount=lkrAmount(tx['amount']);
    if(lines.isEmpty||lines.fold<int>(0,(sum,v)=>sum+cents(v.amount))!=cents(amount)){
      throw StateError('Receipt allocations do not match the transaction');
    }
    return PaymentDetails(transactionId:tx['id'] as String,
      receipt:tx['receipt_number'] as String,studentName:student['student_name'] as String,
      studentCode:student['student_code'] as String,amount:amount,
      collectedAt:tx['collected_at'] as String,timezone:x['timezone'] as String,
      allocations:List.unmodifiable(lines));
  }
}
abstract class PaymentHistorySource {
  Future<PaymentHistoryPage> list(String institute,PaymentHistoryQuery query,
    {String? afterCollectedAt,String? afterId});
  Future<PaymentDetails> details(String institute,String transactionId);
}
class PaymentHistoryRepository implements PaymentHistorySource {
  PaymentHistoryRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));
  Future<Map<String,dynamic>> _rpc(String name,Map<String,dynamic> args)async {
    final user=_user();
    final result=await client.rpc(name,params:args);
    if(_user()!=user)throw StateError('Session changed; discard payment history');
    if(result is! Map)throw StateError('Unexpected history response');
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<PaymentHistoryPage> list(String institute,PaymentHistoryQuery query,
      {String? afterCollectedAt,String? afterId})async {
    if(!validHistoryRange(query.from,query.to))throw ArgumentError('Choose 1–366 calendar days.');
    if((afterCollectedAt==null)!=(afterId==null))throw ArgumentError('Both history cursors required');
    return PaymentHistoryPage.fromJson(await _rpc('list_payment_transactions',{
      'target_institute_id':institute,'from_date':query.from,'to_date_exclusive':query.to,
      'target_student_id':query.studentId,'target_collector_membership_id':query.collectorId,
      'page_size':50,'after_collected_at':afterCollectedAt,'after_id':afterId,
    }));
  }
  @override
  Future<PaymentDetails> details(String institute,String transactionId)async=>
    PaymentDetails.fromJson(await _rpc('get_payment_details',{
      'target_institute_id':institute,'target_transaction_id':transactionId,
      'target_receipt_number':null,
    }));
}
String paymentHistoryError(Object error) {
  if(error is PostgrestException) {
    if(error.code=='42501')return 'Payment history access denied; refresh your permissions.';
    if(error.code=='22023')return 'Invalid date, cursor or receipt selection; refresh the history.';
  }
  if(error is ArgumentError)return error.message.toString();
  return 'Unable to load payment history. Check your connection and retry.';
}
