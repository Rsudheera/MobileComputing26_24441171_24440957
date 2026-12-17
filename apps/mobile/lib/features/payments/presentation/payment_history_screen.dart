import 'package:htmltopdfwidgets/htmltopdfwidgets.dart' as html_pdf;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/payment_history_repository.dart';
import '../data/payment_receipt_repository.dart';

class PaymentHistoryScreen extends StatefulWidget {
  const PaymentHistoryScreen({super.key,required this.instituteId,
    required this.timezone,required this.source,required this.receipts});
  final String instituteId,timezone;
  final PaymentHistorySource source;
  final PaymentReceiptSource receipts;
  @override State<PaymentHistoryScreen> createState()=>_PaymentHistoryScreenState();
}
class _PaymentHistoryScreenState extends State<PaymentHistoryScreen>{
  late String _from,_to;
  String? _student,_collector,_afterTime,_afterId;
  late Future<PaymentHistoryPage> _future;
  final _rows=<PaymentHistoryItem>[];
  bool _hasMore=false,_loadingMore=false;
  String? _message;
  int _epoch=0;
  String get _now=>historyDate(tz.TZDateTime.now(tz.getLocation(widget.timezone)));
  String _local(String iso){
    final date=tz.TZDateTime.from(DateTime.parse(iso).toUtc(),tz.getLocation(widget.timezone));
    return '${historyDate(date)} ${date.hour.toString().padLeft(2,'0')}:${date.minute.toString().padLeft(2,'0')}';
  }
  @override void initState(){
    super.initState();tzdata.initializeTimeZones();
    final today=DateTime.parse(_now);
    _from=historyDate(DateTime(today.year,today.month,1));
    _to=historyDate(today.add(const Duration(days:1)));
    _refresh();
  }
  @override void didUpdateWidget(covariant PaymentHistoryScreen old){
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.timezone!=widget.timezone||
        old.source!=widget.source||old.receipts!=widget.receipts){
      _student=null;_collector=null;_message=null;
      final today=DateTime.parse(_now);
      _from=historyDate(DateTime(today.year,today.month,1));
      _to=historyDate(today.add(const Duration(days:1)));
      _refresh();
    }
  }
  @override void dispose(){_epoch++;super.dispose();}
  PaymentHistoryQuery get _query=>PaymentHistoryQuery(from:_from,to:_to,
    studentId:_student,collectorId:_collector);
  void _refresh(){
    final epoch=++_epoch;
    _rows.clear();_afterTime=null;_afterId=null;_hasMore=false;
    _loadingMore=false;_message=null;
    _future=widget.source.list(widget.instituteId,_query).then((page){
      if(!mounted||epoch!=_epoch)throw StateError('Stale history result');
      _rows.addAll(page.items);_afterTime=page.afterCollectedAt;
      _afterId=page.afterId;_hasMore=page.hasMore;
      return page;
    });
    if(mounted)setState((){});
  }
  Future<void> _pick({required bool start})async{
    final picked=await showDatePicker(context:context,
      initialDate:DateTime.parse(start?_from:_to).subtract(start?Duration.zero:const Duration(days:1)),
      firstDate:DateTime(2000),lastDate:DateTime(2099,12,31));
    if(!mounted||picked==null)return;
    final f=start?historyDate(picked):_from;
    final t=start?_to:historyDate(picked.add(const Duration(days:1)));
    if(!validHistoryRange(f,t)){setState(()=>_message='Select 1–366 collection days.');return;}
    _from=f;_to=t;_refresh();
  }
  Future<void> _more()async{
    if(_loadingMore||!_hasMore||_afterTime==null||_afterId==null)return;
    final epoch=_epoch;
    setState(()=>_loadingMore=true);
    try{
      final page=await widget.source.list(widget.instituteId,_query,
        afterCollectedAt:_afterTime,afterId:_afterId);
      if(!mounted||epoch!=_epoch)return;
      setState((){
        _rows.addAll(page.items);_afterTime=page.afterCollectedAt;
        _afterId=page.afterId;_hasMore=page.hasMore;_message=null;
      });
    }catch(e){
      if(mounted&&epoch==_epoch)setState(()=>_message=paymentHistoryError(e));
    }finally{
      if(mounted&&epoch==_epoch)setState(()=>_loadingMore=false);
    }
  }
  void _scopeStudent(PaymentHistoryItem item){_student=item.studentId;_refresh();}
  void _scopeCollector(PaymentHistoryItem item){_collector=item.collectorId;_refresh();}
  Future<void> _open(PaymentHistoryItem item)async{
    final institute=widget.instituteId;
    final epoch=_epoch;
    final detail=widget.source.details(institute,item.id);
    await showDialog<void>(context:context,builder:(context)=>Dialog(
      child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:600),
        child:PaymentReceiptPanel(
          key:ValueKey('${institute}_${item.id}'),
          detailsFuture:detail,receipts:widget.receipts,
          instituteId:institute,transactionId:item.id,
          isCurrent:()=>mounted&&_epoch==epoch&&widget.instituteId==institute,
        ))));
  }
  @override Widget build(BuildContext context)=>Center(
    child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:920),
      child:ListView(padding:const EdgeInsets.all(16),children:[
        Row(children:[
          Expanded(child:Text('Payment history',style:Theme.of(context).textTheme.headlineSmall)),
          IconButton(tooltip:'Refresh history',onPressed:_refresh,icon:const Icon(Icons.refresh)),
        ]),
        const Text('Cash collected by collection date. These totals differ from fee obligations by billing month.'),
        Wrap(spacing:8,children:[
          OutlinedButton(onPressed:()=>_pick(start:true),child:Text('From: $_from')),
          OutlinedButton(onPressed:()=>_pick(start:false),
            child:Text('Through: ${historyDate(DateTime.parse(_to).subtract(const Duration(days:1)))}')),
        ]),
        if(_student!=null||_collector!=null)Wrap(spacing:8,children:[
          if(_student!=null)InputChip(label:const Text('Student filter'),
            onDeleted:(){_student=null;_refresh();}),
          if(_collector!=null)InputChip(label:const Text('Collector filter'),
            onDeleted:(){_collector=null;_refresh();}),
        ]),
        if(_message!=null)Text(_message!),
        FutureBuilder<PaymentHistoryPage>(future:_future,builder:(context,snapshot){
          if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
          if(snapshot.hasError||!snapshot.hasData){return Column(children:[
            Text(paymentHistoryError(snapshot.error??StateError('Unknown'))),
            TextButton(onPressed:_refresh,child:const Text('Retry')),
          ]);}
          final page=snapshot.requireData;
          return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('${page.count} transaction(s) · LKR ${page.total} collected'),
            Text('Entire filtered period · Timezone: ${page.timezone}',
              style:Theme.of(context).textTheme.bodySmall),
            if(_rows.isEmpty)const Text('No cash transactions for this collection date range.'),
            for(final item in _rows)Card(child:Column(children:[
              ListTile(title:Text('${item.receipt} · LKR ${item.amount}'),
                subtitle:Text('${item.studentCode} · ${item.studentName}\n'
                  '${_local(item.collectedAt)} · ${item.allocationCount} fee allocation(s)'),
                isThreeLine:true,
                onTap:()=>_open(item),
                trailing:const Icon(Icons.receipt_long_outlined)),
              Wrap(spacing:4,children:[
                TextButton(onPressed:()=>_scopeStudent(item),child:const Text('Filter student')),
                TextButton(onPressed:()=>_scopeCollector(item),child:const Text('Filter collector')),
                TextButton(onPressed:()=>_open(item),child:const Text('Receipt details')),
              ]),
            ])),
            if(_hasMore)TextButton(onPressed:_loadingMore?null:_more,
              child:Text(_loadingMore?'Loading…':'Load more history')),
            const Text('Transaction totals include all matching records, not only the loaded page.'),
          ]);
        }),
      ])));
}

class PaymentReceiptPanel extends StatefulWidget{
  const PaymentReceiptPanel({super.key,required this.detailsFuture,
    required this.receipts,required this.instituteId,required this.transactionId,
    required this.isCurrent});
  final Future<PaymentDetails> detailsFuture;
  final PaymentReceiptSource receipts;
  final String instituteId,transactionId;
  final bool Function() isCurrent;
  @override State<PaymentReceiptPanel> createState()=>_PaymentReceiptPanelState();
}
class _PaymentReceiptPanelState extends State<PaymentReceiptPanel>{
  bool _busy=false,_htmlFallback=false;
  String? _message;
  Future<void> _document({required bool print,required bool html})async{
    if(_busy||!widget.isCurrent())return;
    setState((){_busy=true;_message=null;});
    try{
      final result=await widget.receipts.fetch(widget.instituteId,widget.transactionId,
        format:html?'html':'pdf');
      if(!mounted||!widget.isCurrent())return;
      Uint8List bytes=result.bytes;
      var filename=result.filename;
      if(html){
        // The backend supplies escaped script-free HTML. Render through system fonts.
        final pdf=pw.Document();
        final widgets=await html_pdf.HTMLToPdf().convert(utf8.decode(bytes));
        pdf.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,
          build:(context)=>widgets));
        bytes=await pdf.save();
        validatePdfBytes(bytes);
        filename='${filename.substring(0,filename.length-5)}.pdf';
      }
      if(!mounted||!widget.isCurrent())return;
      if(print){
        await Printing.layoutPdf(name:filename,onLayout:(_)=>bytes);
      }else{
        final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
          title:const Text('Share or save receipt?'),
          content:const Text('A shared or saved receipt leaves the app and cannot be revoked. Continue?'),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Continue')),
          ]));
        if(accepted==true&&mounted&&widget.isCurrent()){
          await Printing.sharePdf(bytes:bytes,filename:filename);
        }
      }
    }on ReceiptDocumentException catch(e){
      if(mounted&&widget.isCurrent()){
        setState((){_htmlFallback=e.htmlFallback;_message=e.message;});
      }
    }catch(_){
      if(mounted&&widget.isCurrent()) {
        setState(()=>_message='Receipt unavailable. Retry receipt download only; do not record another payment.');
      }
    }finally{
      if(mounted)setState(()=>_busy=false);
    }
  }
  @override Widget build(BuildContext context)=>Padding(
    padding:const EdgeInsets.all(16),
    child:SingleChildScrollView(child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          Expanded(child:Text('Receipt details',style:Theme.of(context).textTheme.titleLarge)),
          IconButton(onPressed:()=>Navigator.of(context).pop(),
            tooltip:'Close receipt',icon:const Icon(Icons.close)),
        ]),
        FutureBuilder<PaymentDetails>(future:widget.detailsFuture,builder:(context,snapshot){
          if(snapshot.connectionState!=ConnectionState.done)return const CircularProgressIndicator();
          if(snapshot.hasError||!snapshot.hasData){return Text(paymentHistoryError(
            snapshot.error??StateError('Missing receipt')));}
          final data=snapshot.requireData;
          if(!widget.isCurrent()){return const Text('Receipt context changed. Close this window.');}
          return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(data.receipt,style:Theme.of(context).textTheme.titleMedium),
            Text('${data.studentCode} · ${data.studentName}'),
            Text('Cash collected: ${data.collectedAt} · ${data.timezone}'),
            Text('Total: LKR ${data.amount}'),
            for(final item in data.allocations)ListTile(
              title:Text('${item.classCode} · ${item.className}'),
              subtitle:Text('Period: ${item.periodStart} to ${item.periodEnd} (exclusive)'),
              trailing:Text('LKR ${item.amount}'),
            ),
            const Text('Names reflect current directory values; amounts are immutable ledger evidence.'),
            Wrap(spacing:8,runSpacing:8,children:[
              OutlinedButton(onPressed:_busy?null:()=>_document(print:true,html:false),
                child:const Text('Print PDF')),
              FilledButton(onPressed:_busy?null:()=>_document(print:false,html:false),
                child:const Text('Save / share PDF')),
              if(_htmlFallback)...[
                OutlinedButton(onPressed:_busy?null:()=>_document(print:true,html:true),
                  child:const Text('Print HTML fallback')),
                OutlinedButton(onPressed:_busy?null:()=>_document(print:false,html:true),
                  child:const Text('Share HTML fallback as PDF')),
              ],
            ]),
            if(_busy)const LinearProgressIndicator(),
            if(_message!=null)Text(_message!),
          ]);
        }),
      ])));
}
