import 'package:supabase_flutter/supabase_flutter.dart';

String billingMonth(DateTime d)=>'${d.year.toString().padLeft(4,'0')}-${d.month.toString().padLeft(2,'0')}-01';

class MonthlyPolicy {
  const MonthlyPolicy(this.source,this.enabled,this.threshold,this.reduced,this.effective);
  final String source;
  final bool enabled;
  final int threshold,reduced;
  final String? effective;
  factory MonthlyPolicy.parse(Map<String,dynamic> r)=>MonthlyPolicy(
    r['source'] as String,r['reduced_fee_enabled'] as bool,
    (r['eligibility_threshold'] as num).toInt(),
    (r['reduced_fee_percent'] as num).toInt(),r['effective_from'] as String?);
}
class MonthlyPreview {
  const MonthlyPreview(this.status,this.policy,this.scheduled,this.eligible,
    this.rate,this.amount,this.due);
  final String status;
  final MonthlyPolicy policy;
  final int scheduled,eligible;
  final int? rate;
  final num? amount;
  final String? due;
  factory MonthlyPreview.parse(Map<String,dynamic> r){
    if(r['binding']!=false){throw StateError('Not a nonbinding preview');}
    return MonthlyPreview(r['status'] as String,
      MonthlyPolicy.parse(Map<String,dynamic>.from(r['policy'] as Map)),
      (r['scheduled_days'] as num).toInt(),(r['eligible_days'] as num).toInt(),
      (r['rate_percent'] as num?)?.toInt(),r['amount'] as num?,r['due_date'] as String?);
  }
}
class PolicyVersion {
  const PolicyVersion(this.from,this.mode);
  final String from,mode;
  factory PolicyVersion.parse(Map<String,dynamic> r)=>
    PolicyVersion(r['effective_from'] as String,r['mode'] as String);
}
abstract class MonthlyFeeSource {
  Future<MonthlyPolicy> policy(String institute,String month,{String? classId});
  Future<List<PolicyVersion>> versions(String institute,{String? classId});
  Future<void> save(String institute,String month,{String? classId,
    required bool inherit,required bool enabled,required int threshold,required int reduced});
  Future<MonthlyPreview> preview(String institute,String classId,String studentId,String month);
}
class MonthlyFeeRepository implements MonthlyFeeSource {
  MonthlyFeeRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id??(throw StateError('Not signed in'));
  void _check(String user){
    if(_user()!=user){throw StateError('Session changed; refresh institute.');}
  }
  Future<Map<String,dynamic>> _rpc(String op,Map<String,dynamic> params)async{
    final user=_user();
    final result=await client.rpc(op,params:params);
    _check(user);
    if(result is! Map){throw StateError('Unexpected fee API response');}
    return Map<String,dynamic>.from(result);
  }
  @override
  Future<MonthlyPolicy> policy(String institute,String month,{String? classId})async=>
    MonthlyPolicy.parse(await _rpc('get_monthly_fee_policy',{
      'target_institute_id':institute,'target_class_id':classId,'month_start':month}));
  @override
  Future<List<PolicyVersion>> versions(String institute,{String? classId})async{
    final user=_user(),all=<PolicyVersion>[];
    String? cursor;
    while(true){
      _check(user);
      var q=client.from('monthly_fee_policies').select('effective_from,mode')
        .eq('institute_id',institute);
      q=classId==null?q.filter('class_id','is',null):q.eq('class_id',classId);
      if(cursor!=null){q=q.lt('effective_from',cursor);}
      final rows=await q.order('effective_from',ascending:false).limit(100);
      _check(user);
      all.addAll(rows.map(PolicyVersion.parse));
      if(rows.length<100){return all;}
      cursor=rows.last['effective_from'] as String;
    }
  }
  @override
  Future<void> save(String institute,String month,{String? classId,
    required bool inherit,required bool enabled,required int threshold,required int reduced})async{
    if(!inherit&&(threshold<0||threshold>100||reduced<0||reduced>100)){
      throw ArgumentError('Percentages must be whole numbers from 0 to 100.');
    }
    if(inherit&&classId==null){throw ArgumentError('Only a class can inherit a policy.');}
    final result=await _rpc('set_monthly_fee_policy',{
      'target_institute_id':institute,'target_class_id':classId,'effective_month':month,
      'policy_mode':inherit?'INHERIT':'CUSTOM','reduced_enabled':inherit?null:enabled,
      'threshold_percent':inherit?null:threshold,
      'reduced_percent':inherit?null:reduced});
    if(result['id'] is! String||result['mode']!=(inherit?'INHERIT':'CUSTOM')){
      throw StateError('Policy change not confirmed');
    }
  }
  @override
  Future<MonthlyPreview> preview(String institute,String classId,String studentId,String month)async=>
    MonthlyPreview.parse(await _rpc('monthly_fee_preview',{
      'target_institute_id':institute,'target_class_id':classId,
      'target_student_id':studentId,'month_start':month}));
}
String monthlyFeeError(Object e){
  if(e is PostgrestException){
    if(e.code=='42501'){return 'Fee permissions denied; refresh institute access.';}
    if(e.code=='22023'||e.code=='23505'){
      return 'Fee request rejected. Check effective month, dates, class fee, schedule and policy versions.';
    }
    if(e.code=='PGRST202'||e.code=='42883'){
      return 'Fee preview API unavailable. Confirm development migration.';
    }
  }
  if(e is ArgumentError){return e.message.toString();}
  return 'Fee result could not be confirmed; refresh before attempting another change.';
}
