import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/core/config/env.dart';

final _tokenPattern=RegExp(r'^[0-9a-f]{64}$');
final _cardFilePattern=RegExp(r'^class-card-[0-9a-f-]{36}\.(pdf|html)$');
bool isCardToken(String value)=>_tokenPattern.hasMatch(value);
String? cardFilename(String? disposition,String format,String cardId){
  final m=RegExp(r'filename="([^"]+)"').firstMatch(disposition??'');
  final name=m?.group(1);
  if(name==null||!_cardFilePattern.hasMatch(name)||
     name!='class-card-${cardId.toLowerCase()}.$format'){return null;}
  return name;
}
class CardDocument {
  const CardDocument(this.bytes,this.filename,this.format);
  final Uint8List bytes;
  final String filename,format;
}
class CardDocumentError implements Exception{
  const CardDocumentError(this.message,{this.htmlFallback=false});
  final String message;
  final bool htmlFallback;
  @override String toString()=>message;
}
String cardHttpError(int status){
  switch(status){
    case 401: return 'Sign in again to access this card.';
    case 403: return 'Card access denied. Refresh permissions.';
    case 404: return 'Card not found in this institute.';
    case 409: return 'Card inactive, incomplete, or token unavailable. Check card history.';
    case 422: return 'PDF text is unsupported. Use HTML print fallback.';
    default: return 'Card document unavailable. Retry download only.';
  }
}
class CardEmailStatus{
  const CardEmailStatus(this.status,this.attempts,this.simulationOnly,
    this.deliveryConfirmed,this.recipientConfigured,this.failureCode);
  final String status;
  final int attempts;
  final bool simulationOnly,deliveryConfirmed,recipientConfigured;
  final String? failureCode;
  factory CardEmailStatus.fromJson(Map<String,dynamic> x)=>CardEmailStatus(
    x['status'] as String,(x['attempt_count'] as num?)?.toInt()??0,
    x['provider_mode']=='SIMULATION_ONLY',x['delivery_confirmed']==true,
    x['recipient_configured']==true,x['failure_code'] as String?);
}
abstract class CardDocumentSource{
  Future<String> recoverToken(String institute,String card);
  Future<CardDocument> download(String institute,String card,{String format});
  Future<CardEmailStatus> emailStatus(String institute,String card);
  Future<CardEmailStatus> requestEmail(String institute,String card,String requestId);
  Future<String> authorizeWhatsApp(String institute,String card,String token,String requestId);
}
class CardDocumentRepository implements CardDocumentSource{
  CardDocumentRepository(this.client,{http.Client? transport}):_http=transport??http.Client();
  final SupabaseClient client;
  final http.Client _http;
  String _actor()=>client.auth.currentUser?.id??(throw const CardDocumentError('Sign in to access card.'));
  Future<Map<String,dynamic>> _rpc(String name,Map<String,dynamic> params)async{
    final actor=_actor();
    final value=await client.rpc(name,params:params);
    if(_actor()!=actor){throw const CardDocumentError('Account changed. Discard card data.');}
    if(value is! Map){throw const CardDocumentError('Unexpected card server response.');}
    return Map<String,dynamic>.from(value);
  }
  @override
  Future<String> recoverToken(String institute,String card)async{
    final data=await _rpc('recover_class_card_token',{
      'target_institute_id':institute,'target_card_id':card});
    final token=data['qr_token'];
    if(data['status']!='RECOVERED'||data['card_id']!=card||token is! String||
        !isCardToken(token)){throw const CardDocumentError('Card token is unavailable.');}
    return token; // Caller keeps this in ephemeral widget state only.
  }
  @override
  Future<CardDocument> download(String institute,String card,{String format='pdf'})async{
    if(format!='pdf'&&format!='html'){throw ArgumentError('Invalid format.');}
    final user=_actor(),jwt=client.auth.currentSession?.accessToken;
    if(jwt==null){throw const CardDocumentError('Session required.');}
    final uri=Uri.parse('${Env.supabaseUrl}/functions/v1/class-card');
    final response=await _http.post(uri,headers:{
      'Authorization':'Bearer $jwt','apikey':Env.supabasePublishableKey,
      'Content-Type':'application/json','Accept':format=='pdf'?'application/pdf':'text/html',
    },body:jsonEncode({'institute_id':institute,'card_id':card,'format':format}));
    if(_actor()!=user||client.auth.currentSession?.accessToken!=jwt){
      throw const CardDocumentError('Session changed. Discard card document.');
    }
    if(response.statusCode==422){throw const CardDocumentError(
      'PDF cannot represent this card text. Use HTML fallback.',htmlFallback:true);}
    if(response.statusCode!=200){throw CardDocumentError(cardHttpError(response.statusCode));}
    final mime=(response.headers['content-type']??'').toLowerCase();
    if(!mime.startsWith(format=='pdf'?'application/pdf':'text/html')){
      throw const CardDocumentError('Unexpected card document type.');
    }
    final filename=cardFilename(response.headers['content-disposition'],format,card);
    if(filename==null){throw const CardDocumentError('Unsafe card document filename.');}
    final bytes=Uint8List.fromList(response.bodyBytes);
    if(format=='pdf'&&(bytes.length<5||utf8.decode(bytes.sublist(0,5))!='%PDF-')){
      throw const CardDocumentError('Invalid PDF document.');
    }
    if(bytes.isEmpty){throw const CardDocumentError('Empty card document.');}
    return CardDocument(bytes,filename,format);
  }
  @override
  Future<CardEmailStatus> emailStatus(String institute,String card)async=>
    CardEmailStatus.fromJson(await _rpc('get_class_card_email_status',{
      'target_institute_id':institute,'target_card_id':card}));
  @override
  Future<CardEmailStatus> requestEmail(String institute,String card,String requestId)async=>
    CardEmailStatus.fromJson(await _rpc('request_class_card_email',{
      'target_institute_id':institute,'target_card_id':card,'target_request_id':requestId}));
  @override
  Future<String> authorizeWhatsApp(String institute,String card,String token,String requestId)async{
    if(!isCardToken(token)){throw const CardDocumentError('Invalid QR token.');}
    final result=await _rpc('record_class_card_share',{
      'target_institute_id':institute,'target_card_id':card,
      'raw_token':token,'target_request_id':requestId});
    if(!['AUTHORIZED','EXISTING'].contains(result['status'])||
       result['delivery_confirmed']!=false){
      throw const CardDocumentError('Unexpected manual sharing authorization.');
    }
    return result['status'] as String;
  }
}
