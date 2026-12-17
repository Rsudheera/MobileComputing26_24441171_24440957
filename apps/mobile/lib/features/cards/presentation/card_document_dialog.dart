import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:htmltopdfwidgets/htmltopdfwidgets.dart' as html_pdf;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:uuid/uuid.dart';
import '../data/card_document_repository.dart';

/// Deliberately ephemeral. Closing this dialog clears the in-memory QR token.
class CardDocumentDialog extends StatefulWidget{
  const CardDocumentDialog({super.key,required this.source,
    required this.instituteId,required this.cardId,required this.canNotify,
    required this.isCurrent});
  final CardDocumentSource source;
  final String instituteId,cardId;
  final bool canNotify;
  final bool Function() isCurrent;
  @override State<CardDocumentDialog> createState()=>_CardDocumentDialogState();
}
class _CardDocumentDialogState extends State<CardDocumentDialog> with WidgetsBindingObserver{
  String? _token,_message,_emailRequestId,_shareRequestId;
  CardEmailStatus? _email;
  bool _busy=false,_fallback=false;
  int _epoch=0;
  bool get _current=>mounted&&widget.isCurrent();
  @override void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state!=AppLifecycleState.resumed && mounted && _token!=null){
      setState(()=>_token=null);
    }
  }
  @override void didUpdateWidget(covariant CardDocumentDialog old){
    super.didUpdateWidget(old);
    if(old.cardId!=widget.cardId||old.instituteId!=widget.instituteId||
      old.source!=widget.source){
      _epoch++;_token=null;_message=null;_email=null;
      _emailRequestId=null;_shareRequestId=null;_fallback=false;
    }
  }
  @override void dispose(){
    WidgetsBinding.instance.removeObserver(this);
    _epoch++;_token=null;_emailRequestId=null;_shareRequestId=null;
    super.dispose();
  }
  Future<void> _perform(Future<void> Function(int epoch) operation)async{
    if(_busy||!_current){return;}
    final epoch=_epoch;
    setState((){_busy=true;_message=null;});
    try{await operation(epoch);}
    on CardDocumentError catch(e){
      if(_current&&epoch==_epoch){setState((){
        _message=e.message;
        if(e.htmlFallback){_fallback=true;}
      });}
    }catch(_){
      if(_current&&epoch==_epoch){setState(()=>
        _message='Card operation unavailable. Check server status before retrying.');}
    }finally{
      if(_current&&epoch==_epoch){setState(()=>_busy=false);}
    }
  }
  Future<bool> _confirm(String title,String message)async=>
    await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:Text(title),content:Text(message),actions:[
        TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Continue')),
      ]))??false;
  void _reveal()=>_perform((epoch)async{
    final token=await widget.source.recoverToken(widget.instituteId,widget.cardId);
    if(_current&&epoch==_epoch){setState(()=>_token=token);}
  });
  void _hide(){if(mounted){setState(()=>_token=null);}}
  Future<Uint8List> _pdfBytes(CardDocument doc)async{
    if(doc.format=='pdf'){return doc.bytes;}
    final pdf=pw.Document();
    final widgets=await html_pdf.HTMLToPdf().convert(utf8.decode(doc.bytes));
    pdf.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,build:(ctx)=>widgets));
    final bytes=await pdf.save();
    if(bytes.length<5||utf8.decode(bytes.sublist(0,5))!='%PDF-'){
      throw const CardDocumentError('Unable to print HTML fallback.');
    }
    return bytes;
  }
  Future<void> _download({required bool print,required bool html})async{
    await _perform((epoch)async{
      final doc=await widget.source.download(widget.instituteId,widget.cardId,
        format:html?'html':'pdf');
      if(!_current||epoch!=_epoch){return;}
      final bytes=await _pdfBytes(doc);
      if(!_current||epoch!=_epoch){return;}
      final name=html?doc.filename.replaceAll('.html','.pdf'):doc.filename;
      if(print){
        await Printing.layoutPdf(name:name,onLayout:(_)=>bytes);
      }else{
        final yes=await _confirm('Save or share this class card?',
          'The card contains a scannable access token. Only share with the authorized recipient. '
          'Files shared outside the app cannot be recalled.');
        if(yes&&_current&&epoch==_epoch){
          await Printing.sharePdf(bytes:bytes,filename:name);
        }
      }
    });
  }
  void _checkEmail()=>_perform((epoch)async{
    final value=await widget.source.emailStatus(widget.instituteId,widget.cardId);
    if(_current&&epoch==_epoch){setState(()=>_email=value);}
  });
  Future<void> _requestEmail()async{
    if(!await _confirm('Request card email?',
      'This currently uses a SIMULATION ONLY outbox. '
      'No real email delivery will occur. The backend verifies recipient permission.')){return;}
    if(!_current){return;}
    _emailRequestId??=const Uuid().v4();
    await _perform((epoch)async{
      final value=await widget.source.requestEmail(
        widget.instituteId,widget.cardId,_emailRequestId!);
      if(_current&&epoch==_epoch){setState((){
        _email=value;_emailRequestId=null;
        _message='Email request recorded. Delivery is not confirmed.';
      });}
    });
  }
  Future<void> _manualShare()async{
    if(!await _confirm('Authorize manual WhatsApp share?',
      'Select and verify the permitted CARD/WhatsApp recipient before continuing. '
      'The server verifies permission but cannot ensure that you choose the right '
      'recipient in the device sharing dialog. Authorization does NOT confirm delivery.')){return;}
    if(!_current){return;}
    _shareRequestId??=const Uuid().v4();
    await _perform((epoch)async{
      // Raw token remains local to this operation, never persisted in widget state.
      final token=await widget.source.recoverToken(widget.instituteId,widget.cardId);
      if(!_current||epoch!=_epoch){return;}
      final state=await widget.source.authorizeWhatsApp(
        widget.instituteId,widget.cardId,token,_shareRequestId!);
      if(!_current||epoch!=_epoch){return;}
      final doc=await widget.source.download(widget.instituteId,widget.cardId);
      if(!_current||epoch!=_epoch){return;}
      final confirmation=await _confirm('Select recipient in share sheet',
        'Authorization: $state. Verify the intended WhatsApp recipient on your device. '
        'This operation is recorded as authorization, not delivery.');
      if(!confirmation||!_current||epoch!=_epoch){return;}
      await Printing.sharePdf(bytes:doc.bytes,filename:doc.filename);
      if(_current&&epoch==_epoch){setState((){
        _shareRequestId=null;
        _message='Manual sharing opened. No delivery confirmation is available.';
      });}
    });
  }
  @override Widget build(BuildContext context)=>Dialog(child:ConstrainedBox(
    constraints:const BoxConstraints(maxWidth:600),
    child:SingleChildScrollView(child:Padding(padding:const EdgeInsets.all(16),
      child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          Expanded(child:Text('Secure class card',style:Theme.of(context).textTheme.titleLarge)),
          IconButton(onPressed:()=>Navigator.pop(context),tooltip:'Close card',icon:const Icon(Icons.close)),
        ]),
        const Text('Only reveal the QR when required. It is not stored on this device.'),
        if(_token!=null)...[
          Center(child:QrImageView(data:_token!,version:QrVersions.auto,size:220)),
          TextButton(onPressed:_hide,child:const Text('Hide QR now')),
        ]else FilledButton.icon(
          onPressed:_busy?null:_reveal,icon:const Icon(Icons.qr_code),
          label:const Text('Reveal authorized QR')),
        Wrap(spacing:8,runSpacing:8,children:[
          OutlinedButton(onPressed:_busy?null:()=>_download(print:true,html:false),
            child:const Text('Print PDF')),
          FilledButton(onPressed:_busy?null:()=>_download(print:false,html:false),
            child:const Text('Save / share PDF')),
          if(_fallback)...[
            OutlinedButton(onPressed:_busy?null:()=>_download(print:true,html:true),
              child:const Text('Print HTML fallback')),
            OutlinedButton(onPressed:_busy?null:()=>_download(print:false,html:true),
              child:const Text('Share HTML fallback as PDF')),
          ],
        ]),
        if(widget.canNotify)...[
          const Divider(),
          const Text('Delivery status (simulated, not sent)'),
          OutlinedButton(onPressed:_busy?null:_checkEmail,child:const Text('Check email status')),
          if(_email!=null)Text('Status: ${_email!.status} · Attempts: ${_email!.attempts} '
            '· Delivery confirmed: NO · Provider: SIMULATION ONLY'),
          if(_email?.failureCode!=null)Text('Failure: ${_email!.failureCode}'),
          OutlinedButton(onPressed:_busy?null:_requestEmail,
            child:const Text('Request simulated email')),
          OutlinedButton(onPressed:_busy?null:_manualShare,
            child:const Text('Authorize manual WhatsApp share')),
        ],
        if(_busy)const LinearProgressIndicator(),
        if(_message!=null)Text(_message!),
      ])))));
}
