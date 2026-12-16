import 'package:supabase_flutter/supabase_flutter.dart';

/// Formats backend numeric values without floating-point calculations.
String lkrAmount(Object? value) {
  if(value==null){throw const FormatException('Missing monetary amount');}
  final text=value.toString();
  final match=RegExp(r'^(-?)([0-9]+)(?:\.([0-9]{1,2}))?$').firstMatch(text);
  if(match==null){throw const FormatException('Unexpected monetary amount');}
  return '${match.group(1)}${match.group(2)}.${(match.group(3)??'').padRight(2,'0')}';
}
String billingMonthAfter(String month,int months) {
  final date=DateTime.parse(month);
  final next=DateTime(date.year,date.month+months,1);
  return '${next.year.toString().padLeft(4,'0')}-${next.month.toString().padLeft(2,'0')}-01';
}
bool validBillingRange(String from,String to) {
  try {
    final a=DateTime.parse(from),b=DateTime.parse(to);
    if(a.day!=1||b.day!=1||a.year<2000||b.year>2100||b.isBefore(a)||b.isAtSameMomentAs(a)){return false;}
    final length=(b.year-a.year)*12+b.month-a.month;
    return length>=1&&length<=12&&!(b.year==2100&&b.month>1);
  }catch(_){return false;}
}

class ObligationEntry {
  const ObligationEntry({required this.id,required this.studentId,
    required this.studentCode,required this.studentName,required this.classId,
    required this.classCode,required this.className,required this.periodStart,
    required this.periodEnd,required this.dueDate,required this.amount,
    required this.paid,required this.outstanding,required this.settlement,
    required this.dueStatus});
  final String id,studentId,studentCode,studentName,classId,classCode,className;
  final String periodStart,periodEnd,dueDate;
  final String amount,paid,outstanding,settlement,dueStatus;
  bool get canCollect=>settlement=='UNPAID'&&outstanding!='0.00';

  factory ObligationEntry.fromJson(Map<String,dynamic> row)=>ObligationEntry(
    id:row['id'] as String,studentId:row['student_id'] as String,
    studentCode:row['student_code'] as String,studentName:row['student_name'] as String,
    classId:row['class_id'] as String,classCode:row['class_code'] as String,
    className:row['class_name'] as String,
    periodStart:row['period_start'] as String,periodEnd:row['period_end'] as String,
    dueDate:row['due_date'] as String,
    amount:lkrAmount(row['amount']),paid:lkrAmount(row['paid_amount']),
    outstanding:lkrAmount(row['outstanding_amount']),
    settlement:row['settlement_status'] as String,dueStatus:row['due_status'] as String);
}

class ObligationSummary {
  const ObligationSummary({required this.count,required this.paidCount,
    required this.outstandingCount,required this.overdueCount,required this.zeroCount,
    required this.generated,required this.paid,required this.outstanding,
    required this.overdue});
  final int count,paidCount,outstandingCount,overdueCount,zeroCount;
  final String generated,paid,outstanding,overdue;
  factory ObligationSummary.fromJson(Map<String,dynamic> row)=>ObligationSummary(
    count:(row['obligation_count'] as num).toInt(),
    paidCount:(row['paid_count'] as num).toInt(),
    outstandingCount:(row['outstanding_count'] as num).toInt(),
    overdueCount:(row['overdue_count'] as num).toInt(),
    zeroCount:(row['zero_fee_count'] as num).toInt(),
    generated:lkrAmount(row['generated_total']),paid:lkrAmount(row['paid_total']),
    outstanding:lkrAmount(row['outstanding_total']),overdue:lkrAmount(row['overdue_total']));
}
class ObligationPage {
  const ObligationPage({required this.items,required this.summary,required this.asOf,
    required this.hasMore,this.nextDueDate,this.nextId});
  final List<ObligationEntry> items;
  final ObligationSummary summary;
  final String asOf;
  final bool hasMore;
  final String? nextDueDate,nextId;
  factory ObligationPage.fromJson(Map<String,dynamic> row){
    if(row['balance_basis']!='PAYMENT_ALLOCATIONS'||row['payments_supported']!=true||
        row['currency']!='LKR'){
      throw StateError('Ledger balances not available; refusing to show provisional amounts.');
    }
    final cursor=row['next_cursor'];
    final next=cursor is Map?Map<String,dynamic>.from(cursor):<String,dynamic>{};
    final page=ObligationPage(
      items:(row['items'] as List).map((v)=>
        ObligationEntry.fromJson(Map<String,dynamic>.from(v as Map))).toList(),
      summary:ObligationSummary.fromJson(Map<String,dynamic>.from(row['summary'] as Map)),
      asOf:row['as_of_date'] as String,hasMore:row['has_more'] as bool,
      nextDueDate:next['after_due_date'] as String?,nextId:next['after_id'] as String?);
    if(page.hasMore&&(page.nextDueDate==null||page.nextId==null)){
      throw StateError('Incomplete obligation pagination cursor');
    }
    return page;
  }
}
class ObligationQuery {
  const ObligationQuery({required this.fromMonth,required this.toMonth,
    required this.filter,this.studentId,this.classId});
  final String fromMonth,toMonth,filter;
  final String? studentId,classId;
}
abstract class FeeObligationSource {
  Future<ObligationPage> load(String institute,ObligationQuery query,
    {String? afterDueDate,String? afterId});
}
class FeeObligationRepository implements FeeObligationSource {
  FeeObligationRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));
  @override
  Future<ObligationPage> load(String institute,ObligationQuery query,
    {String? afterDueDate,String? afterId})async{
    if(!validBillingRange(query.fromMonth,query.toMonth)){
      throw ArgumentError('Billing range must be between 1 and 12 months.');
    }
    if((afterDueDate==null)!=(afterId==null)){
      throw ArgumentError('Both pagination cursor fields are required.');
    }
    final user=_user();
    final response=await client.rpc('list_fee_obligations',params:{
      'target_institute_id':institute,'from_month':query.fromMonth,
      'to_month_exclusive':query.toMonth,'target_student_id':query.studentId,
      'target_class_id':query.classId,'fee_filter':query.filter,
      'page_size':50,'after_due_date':afterDueDate,'after_id':afterId});
    if(_user()!=user){throw StateError('Session changed; refresh payment data.');}
    if(response is! Map){throw StateError('Unexpected fee obligation response');}
    return ObligationPage.fromJson(Map<String,dynamic>.from(response));
  }
}
String feeObligationError(Object error){
  if(error is PostgrestException){
    if(error.code=='42501'){return 'Payment access denied. Refresh your institute permissions.';}
    if(error.code=='22023'){return 'Invalid fee filter, month range or student/class selection.';}
    if(error.code=='PGRST202'||error.code=='42883'){
      return 'Fee obligation service unavailable. Confirm backend deployment.';
    }
  }
  if(error is ArgumentError){return error.message.toString();}
  return 'Unable to load confirmed ledger balances. Refresh and try again.';
}
