import 'package:supabase_flutter/supabase_flutter.dart';

const recipientPurposes = ['PAYMENT','ATTENDANCE','CLASS_CHANGE','CARD'];

class RecipientRecord {
  const RecipientRecord({required this.id,required this.purpose,required this.type,
    required this.channel,required this.permission,required this.active,
    this.guardianId,this.destination='',this.verifiedAt});
  final String id,purpose,type,channel,permission,destination;
  final String? guardianId,verifiedAt;
  final bool active;
  factory RecipientRecord.fromJson(Map<String,dynamic> row)=>RecipientRecord(
    id:row['id'] as String,purpose:row['purpose'] as String,
    type:row['recipient_type'] as String,channel:row['channel'] as String,
    permission:row['permission_status'] as String,
    active:row['active'] as bool,
    guardianId:row['guardian_id'] as String?,
    destination:row['destination'] as String? ?? '',
    verifiedAt:row['contact_verified_at'] as String?);
}

class RecipientChoice {
  const RecipientChoice({required this.purpose,required this.type,required this.channel,
    required this.permission,required this.contactVerified,this.guardianId});
  final String purpose,type,channel,permission;
  final String? guardianId;
  final bool contactVerified;
  Map<String,dynamic> payload(String studentId)=>{'student_id':studentId,
    'purpose':purpose,'recipient_type':type,'channel':channel,
    'permission_status':permission,'contact_verified':contactVerified,
    if(type=='GUARDIAN') 'guardian_id':guardianId};
  String? validate() {
    if(!recipientPurposes.contains(purpose)) { return 'Invalid notification purpose.'; }
    if(type!='STUDENT'&&type!='GUARDIAN') { return 'Select a recipient.'; }
    if(type=='GUARDIAN'&&(guardianId==null||guardianId!.isEmpty)) { return 'Select a linked guardian.'; }
    if(purpose=='ATTENDANCE'&&(type!='GUARDIAN'||permission!='RECORDED'||channel!='SMS')) {
      return 'Attendance requires a linked guardian, recorded permission and SMS.';
    }
    if(purpose=='CARD') {
      if(channel!='EMAIL'&&channel!='WHATSAPP') { return 'Card sharing supports email or WhatsApp.'; }
    }else if(channel!='SMS') {
      return 'Payment, attendance and class changes use SMS.';
    }
    if(permission!='RECORDED'&&permission!='NOT_REQUIRED') { return 'Select a permission status.'; }
    if(purpose=='ATTENDANCE'&&permission=='NOT_REQUIRED') { return 'Attendance requires recorded permission.'; }
    if(!contactVerified) { return 'Confirm the intended contact has been verified.'; }
    return null;
  }
}

abstract class RecipientSource {
  Future<List<RecipientRecord>> load(String instituteId,String studentId);
  Future<void> configure(String instituteId,String studentId,RecipientChoice choice);
  Future<void> revoke(String instituteId,String recipientId);
}

class RecipientRepository implements RecipientSource {
  RecipientRepository(this.client);
  final SupabaseClient client;
  String _user()=>client.auth.currentUser?.id ?? (throw StateError('Not signed in'));
  void _verify(String user) {
    if(_user()!=user) { throw StateError('Session changed. Refresh access.'); }
  }
  @override
  Future<List<RecipientRecord>> load(String instituteId,String studentId) async {
    final user=_user();
    final rows=<RecipientRecord>[];
    String? cursor;
    while(true){
      _verify(user);
      var query=client.from('student_notification_recipients')
        .select('id,purpose,recipient_type,guardian_id,channel,destination,permission_status,contact_verified_at,active')
        .eq('institute_id',instituteId).eq('student_id',studentId);
      if(cursor!=null) { query=query.gt('id',cursor); }
      final page=await query.order('id').limit(200);
      _verify(user);
      rows.addAll(page.map(RecipientRecord.fromJson));
      if(page.length<200) { break; }
      cursor=page.last['id'] as String;
    }
    rows.sort((a,b)=>a.purpose.compareTo(b.purpose));
    return rows;
  }
  Future<void> _write(String instituteId,String operation,Map<String,dynamic> payload) async {
    final user=_user();
    final response=await client.rpc('recipient_operation',params:{
      'target_institute_id':instituteId,'operation':operation,'payload':payload});
    _verify(user);
    if(response is! Map||response['id'] is! String||response['operation']!=operation){
      throw StateError('Recipient change could not be confirmed');
    }
  }
  @override
  Future<void> configure(String instituteId,String studentId,RecipientChoice choice) {
    final error=choice.validate();
    if(error!=null) { throw ArgumentError(error); }
    return _write(instituteId,'UPSERT_NOTIFICATION_RECIPIENT',choice.payload(studentId));
  }
  @override
  Future<void> revoke(String instituteId,String recipientId)=>
    _write(instituteId,'REVOKE_NOTIFICATION_RECIPIENT',{'recipient_id':recipientId});
}

String recipientError(Object error){
  if(error is PostgrestException){
    if(error.code=='42501') { return 'Recipient management permission denied. Refresh institute access.'; }
    if(error.code=='22023') { return 'Recipient rejected. Check active guardian link, intended contact, permission and verification.'; }
    if(error.code=='23505') { return 'Recipient selection changed. Refresh before retrying.'; }
    if(error.code=='PGRST202'||error.code=='42883') { return 'Recipient service unavailable. Confirm deployment.'; }
  }
  if(error is ArgumentError) { return error.message.toString(); }
  return 'Recipient change could not be confirmed. Refresh current selections before retrying.';
}
