import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../data/cash_payment_repository.dart';
import '../data/cash_intent_store.dart';

class CashPaymentPanel extends StatefulWidget{
  const CashPaymentPanel({super.key,required this.source,required this.store,
    required this.accountId,required this.instituteId,required this.collectorId,
    required this.studentId,required this.obligationIds,required this.onCommitted});
  final CashPaymentSource source;
  final CashIntentStore store;
  final String accountId,instituteId,collectorId;
  final String? studentId;
  final List<String> obligationIds;
  final VoidCallback onCommitted;
  @override
  State<CashPaymentPanel> createState()=>_CashPaymentPanelState();
}
class _CashPaymentPanelState extends State<CashPaymentPanel>{
  final _reference=TextEditingController();
  CashQuote? _quote;
  CashIntent? _intent;
  CashReceipt? _receipt;
  bool _loading=true,_busy=false,_notFound=false,_storageReady=false;
  String _message='';
  int _epoch=0;

  @override
  void initState(){super.initState();_restore();}
  @override
  void didUpdateWidget(covariant CashPaymentPanel old){
    super.didUpdateWidget(old);
    if(old.accountId!=widget.accountId||old.instituteId!=widget.instituteId||
        old.collectorId!=widget.collectorId||old.store!=widget.store){
      _epoch++;
      _intent=null;_receipt=null;_quote=null;_notFound=false;_storageReady=false;_message='';
      _restore();
    }else if(old.studentId!=widget.studentId||
      old.obligationIds.join('|')!=widget.obligationIds.join('|')){
      if(!_loading){_epoch++;}
      _quote=null;_notFound=false;
      if(mounted){setState((){});}
    }
  }
  @override
  void dispose(){_epoch++;_reference.dispose();super.dispose();}

  Future<void> _restore()async{
    final epoch=++_epoch;
    setState(()=>_loading=true);
    try{
      final pending=await widget.store.read(widget.accountId,widget.instituteId,widget.collectorId);
      if(!mounted||epoch!=_epoch){return;}
      setState((){
        _intent=pending;
        _storageReady=true;
        // A SUBMITTED or RECOVERING intent after restart is always uncertain.
        _message=pending==null?'':pending.status==CashIntentStatus.confirmed
          ? 'Previously confirmed receipt: ${pending.receiptNumber??'Unknown'}.'
          : 'An earlier payment intent is stored. Recover it before starting a new collection.';
        _loading=false;
      });
    }catch(_){
      if(mounted&&epoch==_epoch){
        setState((){
          _loading=false;
          _storageReady=false;
          _message='Protected payment storage could not be read. Cash collection is blocked.';
        });
      }
    }
  }
  Future<void> _quoteSelection()async{
    if(_busy||_loading||!_storageReady||_intent!=null||widget.studentId==null||widget.obligationIds.isEmpty){
      return;
    }
    final epoch=++_epoch;
    setState((){_busy=true;_message='';_quote=null;});
    try{
      final quote=await widget.source.quote(widget.instituteId,widget.studentId!,
        widget.obligationIds);
      if(!mounted||epoch!=_epoch){return;}
      setState(()=>_quote=quote);
    }catch(e){
      if(mounted&&epoch==_epoch){setState(()=>_message='Unable to preview cash selection. Refresh balances before confirming.');}
    }finally{
      if(mounted&&epoch==_epoch){setState(()=>_busy=false);}
    }
  }
  Future<void> _recordNew()async{
    final quote=_quote;
    if(_busy||_loading||!_storageReady||_intent!=null||quote==null||widget.studentId==null){return;}
    final selected=sortedCashIds(widget.obligationIds);
    if(quote.studentId!=widget.studentId||
        selected.join('|')!=sortedCashIds(quote.items.map((e)=>e.id)).join('|')){
      setState(()=>_message='Selection changed. Preview again.');
      return;
    }
    String? reference;
    try{reference=normalizeCashReference(_reference.text);}
    catch(e){setState(()=>_message=e.toString());return;}
    final accepted=await _confirmCash('Confirm cash received',
      'Confirm physical cash was received once for this student.\n'
      'Exact total: LKR ${centsString(quote.totalCents)}\n'
      'Obligations: ${selected.length}.\n'
      'This records a financial transaction online. Do not press again after a timeout.');
    if(!mounted||accepted!=true||_intent!=null||
      widget.studentId!=quote.studentId||
      sortedCashIds(widget.obligationIds).join('|')!=selected.join('|')){return;}
    final intent=CashIntent(accountId:widget.accountId,instituteId:widget.instituteId,
      collectorId:widget.collectorId,studentId:quote.studentId,obligationIds:selected,
      requestId:const Uuid().v4(),amountCents:quote.totalCents,
      reference:reference,status:CashIntentStatus.prepared);
    setState((){_busy=true;_message='Saving protected payment intent…';});
    try{
      await widget.store.write(intent);
      if(!mounted){return;}
      setState(()=>_intent=intent);
      await _submit(intent);
    }catch(_){
      if(mounted){
        setState(()=>_message='Could not securely save payment intent. '
          'Do not create a new payment until local storage is checked.');
      }
    }finally{
      if(mounted){setState(()=>_busy=false);}
    }
  }
  Future<void> _submit(CashIntent intent)async{
    _notFound=false;
    // Durable BEFORE network; status change failure prevents submission.
    final submitted=intent.copy(status:CashIntentStatus.submitted);
    await widget.store.write(submitted);
    if(!mounted){return;}
    setState((){_intent=submitted;_message='Submitting the original payment request…';});
    try{
      final receipt=await widget.source.record(submitted);
      await _confirmReceipt(submitted,receipt);
    }catch(e){
      final unknown=submitted.copy(status:CashIntentStatus.unknown);
      try{await widget.store.write(unknown);}
      catch(_){/* Original durable submitted intent remains protected. */}
      if(mounted&&widget.accountId==intent.accountId&&
          widget.instituteId==intent.instituteId&&widget.collectorId==intent.collectorId){
        setState((){
          _intent=unknown;
          _message=cashPaymentError(e);
        });
      }
    }
  }
  Future<void> _confirmReceipt(CashIntent intent,CashReceipt receipt)async{
    if(receipt.amount!=centsString(intent.amountCents)){
      throw StateError('Confirmed cash amount differs from original intent');
    }
    final confirmed=intent.copy(status:CashIntentStatus.confirmed,
      receiptNumber:receipt.receiptNumber);
    await widget.store.write(confirmed);
    if(!mounted||widget.accountId!=intent.accountId||
        widget.instituteId!=intent.instituteId||widget.collectorId!=intent.collectorId){return;}
    setState((){
      _intent=confirmed;
      _receipt=receipt;
      _quote=null;
      _notFound=false;
      _message='Payment committed. Receipt ${receipt.receiptNumber}.';
    });
    widget.onCommitted();
  }
  Future<void> _recover()async{
    final pending=_intent;
    if(_busy||pending==null||pending.status==CashIntentStatus.confirmed){return;}
    setState((){_busy=true;_message='Recovering the original request…';});
    try{
      final recovering=pending.copy(status:CashIntentStatus.recovering);
      await widget.store.write(recovering);
      if(!mounted){return;}
      setState(()=>_intent=recovering);
      final receipt=await widget.source.recover(recovering);
      if(!mounted||widget.accountId!=pending.accountId||
          widget.instituteId!=pending.instituteId||
          widget.collectorId!=pending.collectorId){return;}
      if(receipt!=null){
        await _confirmReceipt(recovering,receipt);
      }else{
        final unknown=recovering.copy(status:CashIntentStatus.unknown);
        await widget.store.write(unknown);
        if(!mounted){return;}
        setState((){
          _intent=unknown;_notFound=true;
          _message='NOT_FOUND means no committed request was visible at this instant. '
            'It does not prove cash was not collected or that an in-flight request cannot commit. '
            'Do not collect cash again. Reconcile with the original collector before retrying.';
        });
      }
    }catch(e){
      if(mounted){setState(()=>_message=cashPaymentError(e));}
    }finally{
      if(mounted){setState(()=>_busy=false);}
    }
  }
  Future<void> _retryOriginal()async{
    final pending=_intent;
    if(_busy||pending==null||pending.status!=CashIntentStatus.unknown||!_notFound){return;}
    final accepted=await _confirmCash('Reconfirm original cash intent',
      'Recovery did not find a committed transaction at that instant. '
      'Have you checked the original physical cash receipt and verified this is the '
      'SAME payment, not a second collection? Retry uses request UUID '
      '${pending.requestId} and amount LKR ${centsString(pending.amountCents)} unchanged.');
    if(!mounted||accepted!=true){return;}
    setState(()=>_busy=true);
    try{await _submit(pending);}
    catch(e){if(mounted){setState(()=>_message=cashPaymentError(e));}}
    finally{if(mounted){setState(()=>_busy=false);}
    }
  }
  Future<void> _closeConfirmed()async{
    final intent=_intent;
    if(_busy||intent==null||intent.status!=CashIntentStatus.confirmed){return;}
    setState(()=>_busy=true);
    try{
      await widget.store.clear(widget.accountId,widget.instituteId,widget.collectorId);
      if(!mounted){return;}
      setState((){
        _intent=null;_receipt=null;_quote=null;_message='';_notFound=false;
      });
    }catch(_){
      if(mounted){setState(()=>_message='Unable to clear confirmed intent securely.');}
    }finally{
      if(mounted){setState(()=>_busy=false);}
    }
  }
  Future<bool?> _confirmCash(String title,String message)=>showDialog<bool>(
    context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:Text(message),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm')),
      ]));
  @override
  Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(12),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text('Cash payment & recovery',style:Theme.of(context).textTheme.titleLarge),
      const Text('Online only. Full settlement; no partial payment, offline queue or automatic retry.'),
      if(_loading)const LinearProgressIndicator(),
      if(_message.isNotEmpty)Text(_message),
      if(_intent case final pending?)...[
        Text('Original request: ${pending.requestId}'),
        Text('Student: ${pending.studentId} · LKR ${centsString(pending.amountCents)}'),
        Text('Status: ${pending.status.name.toUpperCase()}'),
        if(pending.status!=CashIntentStatus.confirmed)
          FilledButton(onPressed:_busy?null:_recover,child:const Text('Recover original payment')),
        if(pending.status==CashIntentStatus.unknown&&_notFound)
          OutlinedButton(onPressed:_busy?null:_retryOriginal,
            child:const Text('Explicitly retry SAME cash intent')),
        if(pending.status==CashIntentStatus.confirmed)...[
          Text('Receipt: ${pending.receiptNumber??_receipt?.receiptNumber??'Confirmed'}'),
          OutlinedButton(onPressed:_busy?null:_closeConfirmed,
            child:const Text('Close confirmed payment')),
        ],
      ]else if(!_loading)...[
        Text(widget.obligationIds.isEmpty
          ? 'Select a positive unpaid fee obligation from the list.'
          : '${widget.obligationIds.length} selected unpaid obligation(s)'),
        OutlinedButton(onPressed:_busy||!_storageReady||widget.obligationIds.isEmpty?null:_quoteSelection,
          child:const Text('Preview selected cash payment')),
        if(_quote case final quote?)...[
          Text('Non-binding quote: LKR ${centsString(quote.totalCents)}',
            style:Theme.of(context).textTheme.titleMedium),
          for(final item in quote.items)
            ListTile(dense:true,title:Text('Class ${item.classId} · LKR ${item.amount}'),
              subtitle:Text('Period: ${item.periodStart} to ${item.periodEnd} (exclusive)')),
          TextField(controller:_reference,maxLength:120,
            decoration:const InputDecoration(labelText:'Cash reference (optional)')),
          FilledButton(onPressed:_busy?null:_recordNew,
            child:const Text('Confirm cash received & record')),
        ],
      ],
      if(_busy)const LinearProgressIndicator(),
    ])));
}
