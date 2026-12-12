import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/payments/data/monthly_fee_repository.dart';
void main(){
  test('billing month snaps to first day',(){
    expect(billingMonth(DateTime(2027,2,25)),'2027-02-01');
  });
  test('policy default is configurable and source is explicit',(){
    final p=MonthlyPolicy.parse({'source':'SYSTEM_DEFAULT','reduced_fee_enabled':true,
      'eligibility_threshold':50,'reduced_fee_percent':60,'effective_from':null});
    expect(p.threshold,50);expect(p.reduced,60);expect(p.effective,isNull);
  });
  test('preview does not mistake NO_SCHEDULE for a zero balance',(){
    final p=MonthlyPreview.parse({'binding':false,'status':'NO_SCHEDULE',
      'policy':{'source':'CLASS','reduced_fee_enabled':false,
        'eligibility_threshold':60,'reduced_fee_percent':40},
      'scheduled_days':0,'eligible_days':0,'rate_percent':null,'amount':null});
    expect(p.amount,isNull);
    expect(p.rate,isNull);
  });
  test('nonbinding preview accepts zero covered days',(){
    final p=MonthlyPreview.parse({'binding':false,'status':'NO_ELIGIBLE_DAYS',
      'policy':{'source':'INSTITUTE','reduced_fee_enabled':true,
        'eligibility_threshold':50,'reduced_fee_percent':60},
      'scheduled_days':4,'eligible_days':0,'rate_percent':0,'amount':0});
    expect(p.amount,0);expect(p.eligible,0);
  });
  test('binding result cannot masquerade as a preview',(){
    expect(()=>MonthlyPreview.parse({'binding':true}),throwsStateError);
  });
  test('fee permission failures are surfaced without raw data',(){
    expect(monthlyFeeError(PostgrestException(message:'no',code:'42501')),
      contains('permissions denied'));
  });
}
