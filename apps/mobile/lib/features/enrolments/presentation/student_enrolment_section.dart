import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../../classes/data/class_repository.dart';
import '../data/enrolment_repository.dart';

class StudentEnrolmentSection extends StatefulWidget {
  const StudentEnrolmentSection({super.key,required this.source,
    required this.classes,required this.instituteId,required this.studentId,
    required this.timezone,required this.canManage});
  final EnrolmentSource source;
  final ClassSource classes;
  final String instituteId,studentId,timezone;
  final bool canManage;
  @override
  State<StudentEnrolmentSection> createState()=>_StudentEnrolmentSectionState();
}
class _StudentEnrolmentSectionState extends State<StudentEnrolmentSection>{
  late Future<EnrolmentPage> _future;
  final _items=<EnrolmentRecord>[];
  String _filter='ALL',_message='';
  String? _nextStart,_nextId;
  late String _asOf;
  bool _more=false,_loading=false,_busy=false;
  int _version=0;
  String get _today=>dateOnly(tz.TZDateTime.now(tz.getLocation(widget.timezone)));
  @override
  void initState() {
    super.initState();
    tzdata.initializeTimeZones();
    _asOf=_today;
    _refresh();
  }
  void _refresh() {
    final version=++_version;
    _items.clear();_nextStart=null;_nextId=null;_more=false;
    _future=widget.source.history(widget.instituteId,widget.studentId,
      asOf:_asOf,filter:_filter).then((page){
        if(!mounted||version!=_version){throw StateError('Stale enrolment data');}
        _items.addAll(page.items);_more=page.more;
        _nextStart=page.nextStart;_nextId=page.nextId;
        return page;
      });
    if(mounted){setState((){});}
  }
  @override
  void didUpdateWidget(covariant StudentEnrolmentSection old) {
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.studentId!=widget.studentId||
        old.source!=widget.source){
      _asOf=_today;_filter='ALL';_message='';_refresh();
    }
  }
  @override
  void dispose(){_version++;super.dispose();}
  Future<void> _loadMore() async {
    if(_loading||!_more||_nextStart==null||_nextId==null){return;}
    final version=_version,afterStart=_nextStart,afterId=_nextId;
    setState(()=>_loading=true);
    try{
      final page=await widget.source.history(widget.instituteId,widget.studentId,
        asOf:_asOf,filter:_filter,afterStart:afterStart,afterId:afterId);
      if(!mounted||version!=_version){return;}
      setState((){
        _items.addAll(page.items);_more=page.more;
        _nextStart=page.nextStart;_nextId=page.nextId;
      });
    }catch(_){
      if(mounted&&version==_version){setState(()=>_message='Could not load more history.');}
    }finally{
      if(mounted&&version==_version){setState(()=>_loading=false);}
    }
  }
  Future<void> _change(Future<void> Function() action) async {
    if(_busy||!widget.canManage){return;}
    setState((){_busy=true;_message='';});
    String message;
    try{await action();message='Enrolment saved.';}
    catch(e){message=enrolmentError(e);}
    if(!mounted){return;}
    setState((){_busy=false;_message=message;});
    _refresh();
  }
  Future<void> _create() async {
    if(!widget.canManage||_busy){return;}
    List<ClassRecord> classes;
    try{classes=await widget.classes.load(widget.instituteId);}
    catch(_){
      if(mounted){setState(()=>_message='Unable to load active classes.');}
      return;
    }
    if(!mounted){return;}
    final input=await showDialog<_CreateInput>(context:context,builder:(_)=>
      _EnrolmentForm(classes:classes.where((c)=>!c.archived).toList(),today:_today));
    if(!mounted||input==null){return;}
    await _change(()=>widget.source.create(widget.instituteId,widget.studentId,
      input.classId,input.start,input.end));
  }
  Future<void> _close(EnrolmentRecord record,String operation) async {
    if(!widget.canManage||_busy||!record.open){return;}
    final selected=await showDatePicker(context:context,
      firstDate:DateTime.parse(record.start),
      lastDate:DateTime(2100),initialDate:DateTime.parse(record.start).isAfter(DateTime.parse(_today))
        ? DateTime.parse(record.start):DateTime.parse(_today));
    if(!mounted||selected==null){return;}
    final end=dateOnly(selected);
    final isComplete=operation=='COMPLETE_ENROLMENT';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(isComplete?'Complete enrolment?':'Withdraw student?'),
      content:Text('The end date $end is exclusive: coverage stops on this date. '
        'The enrolment history remains. Completed enrolments must have elapsed, nonempty coverage. '
        'The backend will reject invalid or extended cutoffs.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm')),
      ]));
    if(!mounted||ok!=true){return;}
    await _change(()=>widget.source.close(widget.instituteId,record.id,operation,end));
  }
  Future<void> _changeAsOf() async {
    final picked=await showDatePicker(context:context,
      firstDate:DateTime(2000),lastDate:DateTime(2100),
      initialDate:DateTime.parse(_asOf));
    if(!mounted||picked==null){return;}
    setState(()=>_asOf=dateOnly(picked));
    _refresh();
  }
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Divider(),
    Row(children:[
      Expanded(child:Text('Class enrolments',style:Theme.of(context).textTheme.titleLarge)),
      IconButton(tooltip:'Refresh enrolments',onPressed:_busy?null:_refresh,
        icon:const Icon(Icons.refresh))
    ]),
    if(_message.isNotEmpty)Text(_message),
    if(_busy)const LinearProgressIndicator(),
    if(widget.canManage)
      FilledButton.icon(onPressed:_busy?null:_create,icon:const Icon(Icons.add),
        label:const Text('Enrol in class')),
    OutlinedButton(onPressed:_changeAsOf,child:Text('History as of $_asOf')),
    Wrap(spacing:6,children:[
      for(final option in ['ALL','CURRENT','UPCOMING','HISTORICAL','CANCELLED'])
        ChoiceChip(label:Text(option),selected:_filter==option,
          onSelected:(_){setState(()=>_filter=option);_refresh();}),
    ]),
    FutureBuilder<EnrolmentPage>(future:_future,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done){
        return const Center(child:CircularProgressIndicator());
      }
      if(snapshot.hasError||!snapshot.hasData){
        return Column(children:[
          const Text('Unable to load student enrolments.'),
          TextButton(onPressed:_refresh,child:const Text('Retry history'))]);
      }
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(_items.isEmpty)const Text('No enrolments match the selected date and filter.'),
        for(final record in _items)
          Card(child:Column(children:[
            ListTile(title:Text('${record.classCode} · ${record.className}'),
              subtitle:Text('Status: ${record.status} · Coverage: ${record.coverage}\n'
                'From: ${record.start} · To (exclusive): ${record.end??'Open-ended'}'
                '${record.classArchived?' · Archived class':''}')),
            if(widget.canManage&&record.open)
              Wrap(spacing:8,children:[
                TextButton(onPressed:_busy?null:()=>_close(record,'WITHDRAW_ENROLMENT'),
                  child:const Text('Withdraw')),
                TextButton(onPressed:_busy?null:()=>_close(record,'COMPLETE_ENROLMENT'),
                  child:const Text('Complete')),
              ])
          ])),
        if(_more)TextButton(onPressed:_loading?null:_loadMore,
          child:Text(_loading?'Loading…':'Load more history')),
        const Text('Coverage is date-derived; a future withdrawal can still be current. '
          'No attendance or payment is recorded here.'),
      ]);
    })
  ]);
}

class _CreateInput{
  const _CreateInput(this.classId,this.start,this.end);
  final String classId,start;
  final String? end;
}
class _EnrolmentForm extends StatefulWidget{
  const _EnrolmentForm({required this.classes,required this.today});
  final List<ClassRecord> classes;
  final String today;
  @override
  State<_EnrolmentForm> createState()=>_EnrolmentFormState();
}
class _EnrolmentFormState extends State<_EnrolmentForm>{
  String? _classId;
  late DateTime _start=DateTime.parse(widget.today);
  DateTime? _end;
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('Enrol student in class'),
    content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,children:[
      InputDecorator(decoration:const InputDecoration(labelText:'Active class'),
        child:DropdownButtonHideUnderline(child:DropdownButton<String>(
          value:_classId,isExpanded:true,hint:const Text('Choose class'),
          items:[for(final c in widget.classes)DropdownMenuItem(
            value:c.id,child:Text('${c.details.code} · ${c.details.name}',
              overflow:TextOverflow.ellipsis))],
          onChanged:(value)=>setState(()=>_classId=value)))),
      TextButton(onPressed:() async {
        final date=await showDatePicker(context:context,initialDate:_start,
          firstDate:DateTime.parse(widget.today),lastDate:DateTime(2100));
        if(mounted&&date!=null){setState(()=>_start=date);}
      },child:Text('Start (inclusive): ${dateOnly(_start)}')),
      TextButton(onPressed:() async {
        final min=DateTime(_start.year,_start.month,_start.day+1);
        final date=await showDatePicker(context:context,initialDate:
          _end!=null&&!_end!.isBefore(min)?_end!:min,
          firstDate:min,lastDate:DateTime(2100));
        if(mounted&&date!=null){setState(()=>_end=date);}
      },child:Text('Optional end (exclusive): ${_end==null?'None':dateOnly(_end!)}')),
      if(_end!=null)
        TextButton(onPressed:()=>setState(()=>_end=null),child:const Text('Clear end date')),
      const Text('One class per enrolment. Overlapping dates in the same class are rejected.'),
    ])),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_classId==null||!validEnrolmentDates(
        dateOnly(_start),_end==null?null:dateOnly(_end!),widget.today)?null:(){
        Navigator.pop(context,_CreateInput(_classId!,dateOnly(_start),
          _end==null?null:dateOnly(_end!)));
      },child:const Text('Enrol')),
    ]);
}
