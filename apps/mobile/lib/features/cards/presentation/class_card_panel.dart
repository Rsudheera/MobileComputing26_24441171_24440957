import '../data/card_document_repository.dart';
import 'card_document_dialog.dart';
import 'package:flutter/material.dart';
import '../data/class_card_repository.dart';

/// Management only. QR tokens are intentionally never persisted in this slice.
class ClassCardPanel extends StatefulWidget{
  const ClassCardPanel({super.key,required this.source,required this.instituteId,
    required this.obligationId,required this.studentLabel,required this.classLabel,
    this.documents,this.canNotify=false});
  final ClassCardSource source;
  final String instituteId,obligationId,studentLabel,classLabel;
  final CardDocumentSource? documents;
  final bool canNotify;
  @override State<ClassCardPanel> createState()=>_ClassCardPanelState();
}
class _ClassCardPanelState extends State<ClassCardPanel>{
  final _cards=<ClassCard>[];
  bool _busy=false,_loading=true,_hasMore=false;
  int? _beforeVersion;
  String? _message;
  int _epoch=0;
  @override void initState(){super.initState();_load();}
  @override void didUpdateWidget(covariant ClassCardPanel old){
    super.didUpdateWidget(old);
    if(old.source!=widget.source||old.instituteId!=widget.instituteId||
       old.obligationId!=widget.obligationId){_epoch++;_load();}
  }
  @override void dispose(){_epoch++;super.dispose();}
  Future<void> _load({bool more=false,bool keepMessage=false})async{
    if(more&&(_busy||!_hasMore))return;
    final epoch=more?_epoch:++_epoch;
    if(mounted){setState((){
      _loading=true;
      if(!keepMessage){_message=null;}
      if(!more){_cards.clear();_beforeVersion=null;_hasMore=false;}
    });}
    try{
      final result=await widget.source.history(widget.instituteId,widget.obligationId,
        beforeVersion:more?_beforeVersion:null);
      if(!mounted||epoch!=_epoch)return;
      setState((){
        _cards.addAll(result.items);_hasMore=result.hasMore;
        _beforeVersion=result.nextVersion;
      });
    }catch(e){
      if(mounted&&epoch==_epoch)setState(()=>_message=cardError(e));
    }finally{
      if(mounted&&epoch==_epoch)setState(()=>_loading=false);
    }
  }
  Future<bool> _confirm(String title,String body)async{
    return (await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:Text(body),actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm')),
      ])))??false;
  }
  Future<void> _issue()async{
    if(_busy||_loading)return;
    if(!await _confirm('Issue class card?',
      'Only eligible fully settled fee obligations can receive a card. '
      'Existing cards may already have been automatically issued. '
      'This action does not record another payment.')){return;}
    if(!mounted)return;
    final epoch=_epoch;
    final institute=widget.instituteId,obligation=widget.obligationId;
    setState(()=>_busy=true);
    try{
      final result=await widget.source.issue(institute,obligation);
      if(!mounted||epoch!=_epoch||widget.instituteId!=institute||widget.obligationId!=obligation)return;
      setState(()=>_message='${result.action}: card version ${result.card.version}. '
        'Use authorized card-document retrieval for secure QR access. '
        'No raw token is retained in this screen.');
      await _load(keepMessage:true);
    }catch(e){
      if(mounted&&epoch==_epoch)setState(()=>_message='${cardError(e)} No automatic replacement was attempted.');
    }finally{
      if(mounted&&widget.instituteId==institute&&widget.obligationId==obligation){
        setState(()=>_busy=false);
      }
    }
  }
  Future<void> _change(ClassCard card,String operation)async{
    if(_busy||_loading||card.status!='ACTIVE')return;
    final reasons=operation=='REPLACE'?cardReplaceReasons:cardRevokeReasons;
    final reason=await showDialog<String>(context:context,builder:(ctx)=>
      SimpleDialog(title:Text('$operation reason'),children:[
        for(final value in reasons)SimpleDialogOption(
          onPressed:()=>Navigator.pop(ctx,value),child:Text(value.replaceAll('_',' '))),
      ]));
    if(reason==null||!mounted)return;
    if(!await _confirm('Confirm $operation?',
      'Card v${card.version} will be ${operation=='REPLACE'?'invalidated and replaced':'revoked permanently'}. '
      'Reason: $reason. This action does not reverse a payment.')){return;}
    if(!mounted)return;
    final epoch=_epoch;
    final institute=widget.instituteId,obligation=widget.obligationId;
    setState(()=>_busy=true);
    try{
      final result=await widget.source.change(institute,card.id,operation,reason);
      if(!mounted||epoch!=_epoch||widget.instituteId!=institute||
          widget.obligationId!=obligation){return;}
      setState(()=>_message='${result.action}: version ${result.card.version}. '
        'Refresh history before acting again; never rotate automatically on retry.');
      await _load(keepMessage:true);
    }catch(e){
      if(mounted&&epoch==_epoch)setState(()=>_message='${cardError(e)} Reconcile the original card version before retrying.');
    }finally{
      if(mounted&&widget.instituteId==institute&&widget.obligationId==obligation){
        setState(()=>_busy=false);
      }
    }
  }
  Future<void> _openDocument(ClassCard card)async{
    final institute=widget.instituteId,obligation=widget.obligationId;
    final epoch=_epoch;
    if(widget.documents==null||card.status!='ACTIVE')return;
    await showDialog<void>(context:context,builder:(ctx)=>CardDocumentDialog(
      source:widget.documents!,instituteId:institute,cardId:card.id,
      canNotify:widget.canNotify,
      isCurrent:()=>mounted&&epoch==_epoch&&widget.instituteId==institute&&
        widget.obligationId==obligation));
  }
  @override Widget build(BuildContext context)=>Card(child:Padding(
    padding:const EdgeInsets.all(12),child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('QR card lifecycle',style:Theme.of(context).textTheme.titleLarge),
        Text('${widget.studentLabel} · ${widget.classLabel}'),
        const Text('Authorized QR display and private documents are available for active cards. ' 
          'Delivery status is never proof of actual email or WhatsApp delivery.'),
        if(_message!=null)Text(_message!),
        if(_loading||_busy)const LinearProgressIndicator(),
        Wrap(spacing:8,runSpacing:8,children:[
          TextButton.icon(onPressed:_busy||_loading?null:()=>_load(),
            icon:const Icon(Icons.refresh),label:const Text('Refresh card history')),
          if(_cards.isEmpty)
            FilledButton(onPressed:_busy||_loading?null:_issue,
              child:const Text('Issue eligible card')),
        ]),
        if(!_loading&&_cards.isEmpty)const Text('No card versions found for this obligation.'),
        for(final card in _cards)ListTile(
          title:Text('Card v${card.version} · ${card.status}'),
          subtitle:Text('Issued: ${card.issuedAt}'
            '${card.reason==null?'':' · Reason: ${card.reason}'}'),
          isThreeLine:false,
          onTap:card.status=='ACTIVE'&&widget.documents!=null?()=>_openDocument(card):null,
          trailing:card.status=='ACTIVE'&&_cards.first.id==card.id?PopupMenuButton<String>(
            enabled:!_busy,
            tooltip:'Card actions',
            onSelected:(action)=>_change(card,action),
            itemBuilder:(_)=>const [
              PopupMenuItem(value:'REPLACE',child:Text('Replace card')),
              PopupMenuItem(value:'REVOKE',child:Text('Revoke card')),
            ],
          ):null,
        ),
        if(_cards.isNotEmpty&&_cards.first.status=='ACTIVE'&&widget.documents!=null)
          TextButton.icon(onPressed:_busy||_loading?null:()=>_openDocument(_cards.first),
            icon:const Icon(Icons.qr_code),label:const Text('View / download active card')),
        if(_hasMore)TextButton(onPressed:_loading||_busy?null:()=>_load(more:true),
          child:const Text('Older card versions')),
      ])));
}
