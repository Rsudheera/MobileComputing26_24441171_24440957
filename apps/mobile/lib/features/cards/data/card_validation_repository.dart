import 'package:supabase_flutter/supabase_flutter.dart';

const cardValidationStatuses = <String>{
  'VALID','INVALID_SESSION','SESSION_NOT_OPEN','CLASS_INACTIVE',
  'INVALID_TOKEN','UNKNOWN_CARD','WRONG_INSTITUTE','WRONG_CLASS',
  'REPLACED','REVOKED','EXPIRED','OUTSIDE_COVERAGE','STUDENT_INACTIVE',
  'ENROLMENT_INACTIVE','PAYMENT_REQUIRED',
};

bool isScannableToken(String? token) =>
    token != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(token);

class CardValidationResult {
  const CardValidationResult({
    required this.status,required this.valid,required this.binding,
    this.studentName,this.studentCode,this.studentId,this.cardId,
    this.sessionId,this.classId,this.instituteId,this.sessionDate,
    this.sessionIsToday,
  });
  final String status;
  final bool valid,binding;
  final String? studentName,studentCode,studentId,cardId,sessionId,classId,
      instituteId,sessionDate;
  final bool? sessionIsToday;

  factory CardValidationResult.fromJson(Map<String,dynamic> value,
      {required String institute,required String classId,
       required String sessionId}) {
    final status=value['status'];
    if(status is! String||!cardValidationStatuses.contains(status)||
       value['valid'] is! bool||value['binding']!=false){
      throw const FormatException('Unexpected card validation response');
    }
    final valid=value['valid'] as bool;
    if(valid!=(status=='VALID')){
      throw const FormatException('Contradictory card validation result');
    }
    if(!valid){
      if(value.keys.toSet().difference({'status','valid','binding'}).isNotEmpty){
        throw const FormatException('Rejected validation returned private fields');
      }
      return CardValidationResult(status:status,valid:false,binding:false);
    }
    if(value['institute_id']!=institute||value['class_id']!=classId||
       value['session_id']!=sessionId||
       value['student_id'] is! String||value['student_code'] is! String||
       value['student_name'] is! String||value['card_id'] is! String||
       value['session_date'] is! String||value['session_is_today'] is! bool){
      throw const FormatException('Validation does not match selected session');
    }
    return CardValidationResult(status:status,valid:true,binding:false,
      instituteId:institute,classId:classId,sessionId:sessionId,
      studentId:value['student_id'] as String,
      studentCode:value['student_code'] as String,
      studentName:value['student_name'] as String,
      cardId:value['card_id'] as String,
      sessionDate:value['session_date'] as String,
      sessionIsToday:value['session_is_today'] as bool);
  }
}

abstract class CardValidationSource {
  Future<CardValidationResult> validate(String institute,String classId,
    String sessionId,String token);
}

class CardValidationRepository implements CardValidationSource {
  CardValidationRepository(this.client);
  final SupabaseClient client;
  @override
  Future<CardValidationResult> validate(String institute,String classId,
      String sessionId,String token)async{
    // Invalid input is sent to no network endpoint and never logged.
    if(!isScannableToken(token)){
      return const CardValidationResult(
        status:'INVALID_TOKEN',valid:false,binding:false);
    }
    final user=client.auth.currentUser?.id;
    final session=client.auth.currentSession?.accessToken;
    if(user==null||session==null){throw StateError('Sign-in required');}
    final response=await client.rpc('validate_class_card',params:{
      'target_institute_id':institute,'target_class_id':classId,
      'target_session_id':sessionId,'qr_token':token,
    });
    if(client.auth.currentUser?.id!=user||
       client.auth.currentSession?.accessToken!=session){
      throw StateError('Session changed during scan');
    }
    if(response is! Map){throw const FormatException('Unexpected validation data');}
    return CardValidationResult.fromJson(Map<String,dynamic>.from(response),
      institute:institute,classId:classId,sessionId:sessionId);
  }
}

String cardValidationMessage(String status) {
  switch(status){
    case 'VALID': return 'Eligible card for selected session. Attendance has NOT been recorded.';
    case 'INVALID_SESSION': return 'Selected session does not belong to this class. Refresh sessions.';
    case 'SESSION_NOT_OPEN': return 'Selected session is cancelled, superseded or finalised.';
    case 'CLASS_INACTIVE': return 'Selected class is archived.';
    case 'INVALID_TOKEN': return 'QR is not a valid class card token.';
    case 'UNKNOWN_CARD': return 'Card token is not recognized.';
    case 'WRONG_INSTITUTE': return 'This card belongs to a different institute.';
    case 'WRONG_CLASS': return 'This card does not cover the selected class.';
    case 'REPLACED': return 'This card was replaced. Scan the latest card.';
    case 'REVOKED': return 'This card was revoked.';
    case 'EXPIRED': return 'Card validity period has expired.';
    case 'OUTSIDE_COVERAGE': return 'Selected session date is outside paid coverage.';
    case 'STUDENT_INACTIVE': return 'Student is inactive.';
    case 'ENROLMENT_INACTIVE': return 'Enrolment is inactive for the selected session.';
    case 'PAYMENT_REQUIRED': return 'Fee settlement is required.';
    default: return 'Validation unavailable. Do not mark attendance.';
  }
}
String cardValidationFailure(Object error){
  if(error is PostgrestException && error.code=='42501'){
    return 'You do not have attendance validation permission. Refresh access.';
  }
  return 'Unable to verify card online. No attendance recorded. Retry when connected.';
}
