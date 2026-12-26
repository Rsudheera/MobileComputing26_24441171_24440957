import '../../students/data/student_repository.dart';
import '../data/monthly_billing_repository.dart';
import '../data/monthly_billing_intent_store.dart';
import 'monthly_billing_screen.dart';
import '../../classes/data/class_repository.dart';
import 'package:tuition_mobile_app/features/cards/data/card_document_repository.dart';
import 'package:tuition_mobile_app/features/cards/data/class_card_repository.dart';
import 'package:tuition_mobile_app/features/cards/presentation/class_card_panel.dart';
import '../data/payment_history_repository.dart';
import '../data/payment_receipt_repository.dart';
import 'payment_history_screen.dart';
import '../data/cash_payment_repository.dart';
import '../data/cash_intent_store.dart';
import 'cash_payment_panel.dart';
import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/fee_obligation_repository.dart';

class FeeObligationScreen extends StatefulWidget {
  const FeeObligationScreen({super.key,required this.source,
    required this.instituteId,required this.timezone,
    this.cashSource,this.intentStore,this.accountId,this.collectorId,
    this.historySource,this.receiptSource,this.cardSource,
    this.cardDocumentSource,this.canNotifyCards=false,
    this.billingSource,this.billingStore,this.classes,
    this.billingStudents,this.isOwner=false});
  final FeeObligationSource source;
  final String instituteId,timezone;
  final CashPaymentSource? cashSource;
  final CashIntentStore? intentStore;
  final PaymentHistorySource? historySource;
  final PaymentReceiptSource? receiptSource;
  final ClassCardSource? cardSource;
  final CardDocumentSource? cardDocumentSource;
  final bool canNotifyCards,isOwner;
  final MonthlyBillingSource? billingSource;
  final MonthlyBillingIntentStore? billingStore;
  final ClassSource? classes;
  final StudentSource? billingStudents;
  final String? accountId,collectorId;
  @override
  State<FeeObligationScreen> createState()=>_FeeObligationScreenState();
}
class _FeeObligationScreenState extends State<FeeObligationScreen>{
  late String _from,_to;
  String _filter='ALL',_message='';
  String? _studentId,_classId,_nextDueDate,_nextId;
  late Future<ObligationPage> _future;
  final _items=<ObligationEntry>[];
  final _selectedPaymentIds=<String>{};
  String? _selectedPaymentStudent;
  String _selectionMessage='';
  bool _hasMore=false,_loadingMore=false;
  int _epoch=0;
  bool _showHistory=false,_showBilling=false;
  String get _currentMonth {
    final now=tz.TZDateTime.now(tz.getLocation(widget.timezone));
    return '${now.year.toString().padLeft(4,'0')}-${now.month.toString().padLeft(2,'0')}-01';
  }
  ObligationQuery get _query=>ObligationQuery(
    fromMonth:_from,toMonth:_to,filter:_filter,studentId:_studentId,classId:_classId);
  @override
  void initState(){
    super.initState();
    tzdata.initializeTimeZones();
    _from=_currentMonth;_to=billingMonthAfter(_from,1);
    _refresh();
  }
  @override
  void didUpdateWidget(covariant FeeObligationScreen old){
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.source!=widget.source||
        old.timezone!=widget.timezone||old.accountId!=widget.accountId||
        old.collectorId!=widget.collectorId){
      _from=_currentMonth;_to=billingMonthAfter(_from,1);
      _filter='ALL';_studentId=null;_classId=null;_message='';
      _selectedPaymentIds.clear();_selectedPaymentStudent=null;
      _showHistory=false;_showBilling=false;
      _refresh();
    }
  }
  @override
  void dispose(){_epoch++;super.dispose();}
  void _refresh(){
    final epoch=++_epoch;
    _items.clear();_nextDueDate=null;_nextId=null;
    _selectedPaymentIds.clear();_selectedPaymentStudent=null;_selectionMessage='';
    _hasMore=false;_loadingMore=false;_message='';
    _future=widget.source.load(widget.instituteId,_query).then((page){
      if(!mounted||epoch!=_epoch){throw StateError('Stale fee request');}
      _items.addAll(page.items);
      _hasMore=page.hasMore;_nextDueDate=page.nextDueDate;_nextId=page.nextId;
      return page;
    });
    if(mounted){setState((){});}
  }
  Future<void> _selectMonth({required bool start})async{
    final picked=await showDatePicker(context:context,
      initialDate:DateTime.parse(start?_from:billingMonthAfter(_to,-1)),
      firstDate:DateTime(2000),lastDate:DateTime(2099,12,31),
      initialDatePickerMode:DatePickerMode.year);
    if(!mounted||picked==null){return;}
    final month='${picked.year.toString().padLeft(4,'0')}-${picked.month.toString().padLeft(2,'0')}-01';
    final from=start?month:_from;
    final to=start?_to:billingMonthAfter(month,1);
    if(!validBillingRange(from,to)){
      setState(()=>_message='Select a range of 1 to 12 billing months.');
      return;
    }
    _from=from;_to=to;_refresh();
  }
  void _scopeStudent(ObligationEntry entry){
    _studentId=entry.studentId;
    _refresh();
  }
  void _scopeClass(ObligationEntry entry){
    _classId=entry.classId;
    _refresh();
  }
  Future<void> _more()async{
    if(_loadingMore||!_hasMore||_nextDueDate==null||_nextId==null){return;}
    final epoch=_epoch;
    final q=_query;
    final afterDate=_nextDueDate,afterId=_nextId;
    setState(()=>_loadingMore=true);
    try{
      final page=await widget.source.load(widget.instituteId,q,
        afterDueDate:afterDate,afterId:afterId);
      if(!mounted||epoch!=_epoch){return;}
      setState((){
        _items.addAll(page.items);
        _hasMore=page.hasMore;
        _nextDueDate=page.nextDueDate;_nextId=page.nextId;
        _message='';
      });
    }catch(e){
      if(mounted&&epoch==_epoch){setState(()=>_message=feeObligationError(e));}
    }finally{
      if(mounted&&epoch==_epoch){setState(()=>_loadingMore=false);}
    }
  }
  Future<void> _openCardManagement(ObligationEntry entry) async {
    final source = widget.cardSource;
    if (source == null || entry.settlement != 'PAID') return;
    final institute = widget.instituteId;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('QR card management')),
        body: SafeArea(child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text('Paid class fee · ${entry.periodStart}',
                style: Theme.of(context).textTheme.bodyMedium),
            ClassCardPanel(
              key: ValueKey('card-page-${institute}-${entry.id}'),
              source: source,
              instituteId: institute,
              documents: widget.cardDocumentSource,
              canNotify: widget.canNotifyCards,
              obligationId: entry.id,
              studentLabel: '${entry.studentCode} · ${entry.studentName}',
              classLabel: '${entry.classCode} · ${entry.className}',
            ),
          ]),
        ))),
      ),
    ));
  }

  void _toggleCash(ObligationEntry entry,bool checked){
    if(!entry.canCollect){return;}
    if(checked&&_selectedPaymentStudent!=null&&_selectedPaymentStudent!=entry.studentId){
      setState(()=>_selectionMessage='One cash payment can contain obligations for only one student.');
      return;
    }
    if(checked&&_selectedPaymentIds.length>=50){
      setState(()=>_selectionMessage='Select no more than 50 obligations per payment.');
      return;
    }
    setState((){
      if(checked){_selectedPaymentIds.add(entry.id);_selectedPaymentStudent=entry.studentId;}
      else{
        _selectedPaymentIds.remove(entry.id);
        if(_selectedPaymentIds.isEmpty){_selectedPaymentStudent=null;}
      }
      _selectionMessage='';
    });
  }
  @override
  Widget build(BuildContext context)=>Center(child:ConstrainedBox(
    constraints:const BoxConstraints(maxWidth:920),
    child:_showBilling&&widget.isOwner&&widget.billingSource!=null&&
       widget.billingStore!=null&&widget.classes!=null&&
       widget.accountId!=null&&widget.collectorId!=null
      ? Column(children:[
          Align(alignment:Alignment.centerLeft,child:TextButton.icon(
            onPressed:(){setState((){_showBilling=false;_refresh();});},
            icon:const Icon(Icons.arrow_back),
            label:const Text('Fee obligations'))),
          Expanded(child:MonthlyBillingScreen(
            source:widget.billingSource!,store:widget.billingStore!,
            classes:widget.classes!,studentSource:widget.billingStudents,
            accountId:widget.accountId!,
            instituteId:widget.instituteId,membershipId:widget.collectorId!,
            timezone:widget.timezone,onCommitted:_refresh)),
        ])
      :_showHistory&&widget.historySource!=null&&widget.receiptSource!=null
      ? Column(children:[
          Align(alignment:Alignment.centerLeft,child:TextButton.icon(
            onPressed:()=>setState(()=>_showHistory=false),
            icon:const Icon(Icons.arrow_back),label:const Text('Fee obligations'))),
          Expanded(child:PaymentHistoryScreen(
            key:ValueKey('history-${widget.instituteId}-${widget.accountId}-${widget.collectorId}'),
            instituteId:widget.instituteId,timezone:widget.timezone,
            source:widget.historySource!,receipts:widget.receiptSource!)),
        ])
      :ListView(padding:const EdgeInsets.all(16),children:[
      if(widget.isOwner&&widget.billingSource!=null&&
          widget.billingStore!=null&&widget.classes!=null&&
          widget.accountId!=null&&widget.collectorId!=null)
        FilledButton.icon(
          key:const ValueKey('open-monthly-billing'),
          onPressed:()=>setState(()=>_showBilling=true),
          icon:const Icon(Icons.receipt_long),
          label:const Text('Generate monthly fees')),
      Row(children:[
        Expanded(child:Text('Fee obligations & balances',
          style:Theme.of(context).textTheme.headlineSmall)),
        if(widget.historySource!=null&&widget.receiptSource!=null)
          TextButton.icon(onPressed:()=>setState(()=>_showHistory=true),
            icon:const Icon(Icons.receipt_long),label:const Text('History')),
        IconButton(onPressed:_refresh,tooltip:'Refresh balances',
          icon:const Icon(Icons.refresh)),
      ]),
      const Text('Ledger-derived balances for generated obligations only. '
        'No issued obligation does not prove the student owes nothing. '
        'Cash collection is online-only and must be confirmed from a current quote.'),
      Wrap(spacing:8,runSpacing:4,children:[
        OutlinedButton(onPressed:()=>_selectMonth(start:true),
          child:Text('From: $_from')),
        OutlinedButton(onPressed:()=>_selectMonth(start:false),
          child:Text('Through: ${billingMonthAfter(_to,-1)}')),
      ]),
      const SizedBox(height:8),
      DropdownButton<String>(
        value:_filter,isExpanded:true,
        items:[for(final v in const ['ALL','OUTSTANDING','UNPAID','PAID',
          'OVERDUE','DUE_TODAY','UPCOMING','ZERO_FEE'])
          DropdownMenuItem(value:v,child:Text(v.replaceAll('_',' ')))],
        onChanged:(v){if(v!=null){_filter=v;_refresh();}},
      ),
      if(_studentId!=null||_classId!=null)
        Wrap(spacing:8,children:[
          if(_studentId!=null)InputChip(label:const Text('Student filter'),
            onDeleted:(){_studentId=null;_refresh();}),
          if(_classId!=null)InputChip(label:const Text('Class filter'),
            onDeleted:(){_classId=null;_refresh();}),
        ]),
      if(_message.isNotEmpty)Text(_message),
      if(_selectionMessage.isNotEmpty)Text(_selectionMessage),
      FutureBuilder<ObligationPage>(future:_future,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done){
          return const Center(child:CircularProgressIndicator());
        }
        if(snapshot.hasError||!snapshot.hasData){
          return Column(children:[
            Text(feeObligationError(snapshot.error??StateError('No balance data'))),
            TextButton(onPressed:_refresh,child:const Text('Retry balances')),
          ]);
        }
        final page=snapshot.requireData;
        final summary=page.summary;
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('As of ${page.asOf} · LKR · ${summary.count} matching obligations',
            style:Theme.of(context).textTheme.bodySmall),
          Wrap(spacing:8,runSpacing:8,children:[
            _total(context,'Generated',summary.generated),
            _total(context,'Paid',summary.paid),
            _total(context,'Outstanding',summary.outstanding),
            _total(context,'Overdue',summary.overdue),
          ]),
          Text('${summary.paidCount} paid · ${summary.outstandingCount} unpaid · '
            '${summary.zeroCount} zero-fee · ${summary.overdueCount} overdue'),
          const SizedBox(height:12),
          if(widget.cashSource!=null&&widget.intentStore!=null&&
              widget.accountId!=null&&widget.collectorId!=null)
            CashPaymentPanel(source:widget.cashSource!,store:widget.intentStore!,
              accountId:widget.accountId!,instituteId:widget.instituteId,
              collectorId:widget.collectorId!,studentId:_selectedPaymentStudent,
              obligationIds:_selectedPaymentIds.toList()..sort(),
              onCommitted:_refresh),
          if(_items.isEmpty)const Text('No issued obligations match these filters.'),
          for(final entry in _items)
            Card(child:Padding(padding:const EdgeInsets.all(8),child:Column(
              crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('${entry.studentCode} · ${entry.studentName}',
                  style:Theme.of(context).textTheme.titleMedium),
                Text('${entry.classCode} · ${entry.className}'),
                Text('Billing: ${entry.periodStart} to ${entry.periodEnd} (exclusive)'),
                Text('Due: ${entry.dueDate} · ${entry.settlement} · ${entry.dueStatus}'),
                Text('Fee: LKR ${entry.amount} · Paid: LKR ${entry.paid}'),
                Text('Outstanding: LKR ${entry.outstanding}'),
                if(entry.canCollect&&widget.cashSource!=null)
                  CheckboxListTile(value:_selectedPaymentIds.contains(entry.id),
                    title:const Text('Select for full cash payment'),
                    onChanged:(v)=>_toggleCash(entry,v??false),controlAffinity:ListTileControlAffinity.leading),
                if(entry.settlement=='PAID'&&widget.cardSource!=null)
                  OutlinedButton.icon(
                    key:ValueKey('open-qr-cards-${entry.id}'),
                    onPressed:()=>_openCardManagement(entry),
                    icon:const Icon(Icons.qr_code),
                    label:const Text('QR card management')),
                Wrap(spacing:4,children:[
                  TextButton(onPressed:()=>_scopeStudent(entry),
                    child:const Text('Filter to student')),
                  TextButton(onPressed:()=>_scopeClass(entry),
                    child:const Text('Filter to class')),
                ]),
              ]))),
          if(_hasMore)TextButton(onPressed:_loadingMore?null:_more,
            child:Text(_loadingMore?'Loading…':'Load more obligations')),
          const SizedBox(height:12),
          const Text('Totals cover all matched obligations, not only the rows loaded. '
            'Payment history by collection date is a separate view.'),
        ]);
      }),
    ])));
  Widget _total(BuildContext context,String label,String amount)=>Card(
    child:Padding(padding:const EdgeInsets.all(12),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(label,style:Theme.of(context).textTheme.labelMedium),
        Text('LKR $amount',style:Theme.of(context).textTheme.titleMedium),
      ])));
}
