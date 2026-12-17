import 'package:tuition_mobile_app/core/config/env.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class ReceiptDownload {
  const ReceiptDownload(this.bytes,this.filename,this.format);
  final Uint8List bytes;
  final String filename,format;
}
class ReceiptDocumentException implements Exception{
  const ReceiptDocumentException(this.message,{this.htmlFallback=false});
  final String message;
  final bool htmlFallback;
  @override String toString()=>message;
}
String receiptDocumentError(int status,String body){
  if(status==401)return 'Sign in again before downloading this receipt.';
  if(status==403)return 'You are not authorized to download this receipt.';
  if(status==404)return 'Receipt not found in the selected institute.';
  if(status==409)return 'Receipt ledger needs administrator reconciliation.';
  if(status==422)return 'PDF cannot represent this text; use the HTML print fallback.';
  if(status==503)return 'Receipt generation temporarily unavailable; retry this download only.';
  return 'Receipt download failed (HTTP $status). Payment remains unchanged.';
}
String? safeReceiptFilename(String? header,String format){
  if(header==null)return null;
  final match=RegExp(r'filename="?([^";]+)"?',caseSensitive:false).firstMatch(header);
  final name=match?.group(1);
  if(name==null||!RegExp(r'^RCPT-[0-9A-F]{32}\.(pdf|html)$').hasMatch(name))return null;
  if(!name.endsWith('.$format'))return null;
  return name;
}
void validatePdfBytes(Uint8List bytes) {
  if(bytes.length<8||utf8.decode(bytes.sublist(0,5),allowMalformed:true)!='%PDF-'){
    throw const ReceiptDocumentException('Invalid PDF response; no file was saved.');
  }
}
abstract class PaymentReceiptSource{
  Future<ReceiptDownload> fetch(String institute,String transactionId,{String format});
}
class PaymentReceiptRepository implements PaymentReceiptSource{
  PaymentReceiptRepository(this.client,{http.Client? httpClient}):
    _http=httpClient??http.Client();
  final SupabaseClient client;
  final http.Client _http;
  @override
  Future<ReceiptDownload> fetch(String institute,String transactionId,{String format='pdf'})async{
    if(format!='pdf'&&format!='html')throw ArgumentError('Invalid receipt format');
    final user=client.auth.currentUser?.id;
    final jwt=client.auth.currentSession?.accessToken;
    if(user==null||jwt==null)throw const ReceiptDocumentException('Sign in before downloading.');
    final uri=Uri.parse('${Env.supabaseUrl}/functions/v1/payment-receipt');
    final response=await _http.post(uri,headers:{
      'Authorization':'Bearer $jwt','apikey':Env.supabasePublishableKey,
      'Content-Type':'application/json','Accept':format=='pdf'?'application/pdf':'text/html',
    },body:jsonEncode({'institute_id':institute,'transaction_id':transactionId,'format':format}));
    if(client.auth.currentUser?.id!=user||client.auth.currentSession?.accessToken!=jwt){
      throw const ReceiptDocumentException('Session changed; discard downloaded receipt.');
    }
    if(response.statusCode==422){
      throw const ReceiptDocumentException('PDF text unsupported; print the HTML version.',
        htmlFallback:true);
    }
    if(response.statusCode!=200){
      throw ReceiptDocumentException(receiptDocumentError(response.statusCode,response.body));
    }
    final ct=(response.headers['content-type']??'').toLowerCase();
    final expected=format=='pdf'?'application/pdf':'text/html';
    if(!ct.startsWith(expected)){throw const ReceiptDocumentException('Unexpected receipt content type.');}
    final filename=safeReceiptFilename(response.headers['content-disposition'],format);
    if(filename==null){throw const ReceiptDocumentException('Unsafe receipt attachment name.');}
    final bytes=Uint8List.fromList(response.bodyBytes);
    if(format=='pdf'){validatePdfBytes(bytes);}
    else if(bytes.isEmpty){throw const ReceiptDocumentException('Empty HTML receipt.');}
    return ReceiptDownload(bytes,filename,format);
  }
}
