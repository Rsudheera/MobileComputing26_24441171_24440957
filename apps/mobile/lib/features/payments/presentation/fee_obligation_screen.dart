import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/fee_obligation_repository.dart';

class FeeObligationScreen extends StatefulWidget {
  const FeeObligationScreen({super.key,required this.source,
    required this.instituteId,required this.timezone});
  final FeeObligationSource source;
  final String instituteId,timezone;
  @override
  State<FeeObligationScreen> createState()=>_FeeObligationScreenState();
}
class _FeeObligationScreenState extends State<FeeObligationScreen>{
  late String _from,_to;
  String _filter='ALL',_message='';
  String? _studentId,_classId,_nextDueDate,_nextId;
  late Future<ObligationPage> _future;
  final _items=<ObligationEntry>[];
  bool _hasMore=false,_loadingMore=false;
  int _epoch=0;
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
        old.timezone!=widget.timezone){
      _from=_currentMonth;_to=billingMonthAfter(_from,1);
      _filter='ALL';_studentId=null;_classId=null;_message='';
      _refresh();
    }
  }
  @override
  void dispose(){_epoch++;super.dispose();}
  void _refresh(){
    final epoch=++_epoch;
    _items.clear();_nextDueDate=null;_nextId=null;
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
  @override
  Widget build(BuildContext context)=>Center(child:ConstrainedBox(
    constraints:const BoxConstraints(maxWidth:920),
    child:ListView(padding:const EdgeInsets.all(16),children:[
      Row(children:[
        Expanded(child:Text('Fee obligations & balances',
          style:Theme.of(context).textTheme.headlineSmall)),
        IconButton(onPressed:_refresh,tooltip:'Refresh balances',
          icon:const Icon(Icons.refresh)),
      ]),
      const Text('Ledger-derived balances for generated obligations only. '
        'No issued obligation does not prove the student owes nothing. '
        'Cash collection will be added in MOB-13.3.'),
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
