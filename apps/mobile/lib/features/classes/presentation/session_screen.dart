import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/session_repository.dart';

class SessionScreen extends StatefulWidget {
  const SessionScreen({super.key,required this.source,required this.instituteId,
    required this.classId,required this.timezone,required this.canManage,required this.isOwner});
  final SessionRepository source;
  final String instituteId,classId,timezone;
  final bool canManage,isOwner;
  @override
  State<SessionScreen> createState()=>_SessionScreenState();
}
class _SessionScreenState extends State<SessionScreen> {
  late Future<List<ClassSession>> _future;
  bool _busy=false;
  String? _message;
  String _filter='Upcoming';
  tz.Location get _zone=>tz.getLocation(widget.timezone);
  String _format(DateTime d)=>DateFormat('yyyy-MM-dd HH:mm').format(tz.TZDateTime.from(d,_zone));
  @override
  void initState(){
    super.initState();
    tzdata.initializeTimeZones();
    _reload();
  }
  void _reload(){_future=widget.source.load(widget.instituteId,widget.classId);}
  Future<void> _action(String op,[ClassSession? session]) async {
    if (_busy || !widget.canManage) {return;}
    final payload=await showDialog<Map<String,dynamic>>(context:context,
      builder:(_)=>SessionForm(operation:op,zone:_zone,session:session));
    if (!mounted || payload==null || !widget.canManage || _busy) {return;}
    setState((){_busy=true;_message=null;});
    String message;
    try {
      message=await widget.source.write(widget.instituteId,widget.classId,op,payload);
    } catch(e){message=sessionError(e);}
    if (!mounted) {return;}
    setState((){_busy=false;_message=message;_reload();});
  }
  Future<void> _history(ClassSession s) async {
    if (!widget.isOwner) {return;}
    final future=widget.source.history(widget.instituteId,s.id);
    await showDialog<void>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Session change history'),
      content:SizedBox(width:420,child:FutureBuilder<List<Map<String,dynamic>>>(future:future,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done){return const Center(child:CircularProgressIndicator());}
        if(snapshot.hasError){return const Text('Unable to load history.');}
        final rows=snapshot.data??[];
        return SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(rows.isEmpty) const Text('No recorded changes.'),
          for(final row in rows) ListTile(title:Text(row['change_type'].toString()),
            subtitle:Text("${row['reason']}\nChanged: ${_format(DateTime.parse(row['changed_at'] as String))}\nOriginal: ${_format(DateTime.parse(row['old_starts_at'] as String))} – ${_format(DateTime.parse(row['old_ends_at'] as String))}${row['new_starts_at']==null?'':'\nReplacement: ${_format(DateTime.parse(row['new_starts_at'] as String))} – ${_format(DateTime.parse(row['new_ends_at'] as String))}'}")),
        ]));
      })),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Close'))]));
  }
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Row(children:[Expanded(child:Text('Class sessions',style:Theme.of(context).textTheme.titleLarge)),
      IconButton(tooltip:'Refresh sessions',onPressed:_busy?null:()=>setState(_reload),icon:const Icon(Icons.refresh))]),
    Text('Times shown in ${widget.timezone}'),
    if(!widget.canManage) const Text('Read-only sessions.'),
    if(_busy) const LinearProgressIndicator(),
    if(_message!=null) Text(_message!),
    FutureBuilder<List<ClassSession>>(future:_future,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done){return const Center(child:CircularProgressIndicator());}
      if(snapshot.hasError||!snapshot.hasData){return Column(children:[
        const Text('Unable to load sessions.'),TextButton(onPressed:()=>setState(_reload),child:const Text('Retry sessions'))]);}
      final now=DateTime.now();
      final rows=snapshot.data!.where((s)=>_filter=='All'||(_filter=='Upcoming'?s.editable(now):!s.editable(now))).toList();
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(widget.canManage) ...[
          FilledButton(onPressed:_busy?null:()=>_action('CREATE_SESSION'),child:const Text('Create session')),
          OutlinedButton(onPressed:_busy?null:()=>_action('GENERATE_SESSIONS'),child:const Text('Generate from timetable')),
        ],
        DropdownButton<String>(value:_filter,isExpanded:true,items:[
          for(final f in ['Upcoming','History','All']) DropdownMenuItem(value:f,child:Text(f))],
          onChanged:(v)=>setState(()=>_filter=v??'Upcoming')),
        if(rows.isEmpty) const Text('No matching sessions.'),
        for(final s in rows) Card(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          ListTile(title:Text('${_format(s.start)} – ${_format(s.end)}'),
            subtitle:Text('${s.venue} · ${s.status}${s.previousId==null?'':' · Rescheduled replacement'}')),
          Wrap(children:[
            if(widget.canManage&&s.editable(now)) ...[
              TextButton(onPressed:_busy?null:()=>_action('RESCHEDULE_SESSION',s),child:const Text('Reschedule')),
              TextButton(onPressed:_busy?null:()=>_action('CANCEL_SESSION',s),child:const Text('Cancel session')),
            ],
            if(widget.isOwner) TextButton(onPressed:_busy?null:()=>_history(s),child:const Text('Change history')),
          ]),
        ])),
      ]);
    }),
  ]);
}
class SessionForm extends StatefulWidget {
  const SessionForm({super.key,required this.operation,required this.zone,this.session});
  final String operation;
  final tz.Location zone;
  final ClassSession? session;
  @override
  State<SessionForm> createState()=>_SessionFormState();
}
class _SessionFormState extends State<SessionForm>{
  late final _venue=TextEditingController(text:widget.session?.venue??'');
  final _reason=TextEditingController();
  late final _today=tz.TZDateTime.now(widget.zone);
  late DateTime _date=DateTime(_today.year,_today.month,_today.day);
  late DateTime _to=DateTime(_today.year,_today.month,_today.day+7);
  TimeOfDay _start=const TimeOfDay(hour:9,minute:0),_end=const TimeOfDay(hour:11,minute:0);
  String? _error;
  bool get _generate=>widget.operation=='GENERATE_SESSIONS';
  bool get _cancel=>widget.operation=='CANCEL_SESSION';
  bool get _reasonRequired=>widget.session!=null;
  @override
  void dispose(){_venue.dispose();_reason.dispose();super.dispose();}
  String _iso(DateTime d)=>DateFormat('yyyy-MM-dd').format(d);
  Future<void> _pickDate(bool end) async {
    final picked=await showDatePicker(context:context,initialDate:end?_to:_date,
      firstDate:DateTime(_today.year,_today.month,_today.day),lastDate:DateTime(9999,12,31));
    if(mounted&&picked!=null){setState((){if(end){_to=picked;}else{_date=picked;}});}
  }
  Future<void> _pickTime(bool end) async {
    final picked=await showTimePicker(context:context,initialTime:end?_end:_start);
    if(mounted&&picked!=null){setState((){if(end){_end=picked;}else{_start=picked;}});}
  }
  void _save(){
    final payload=<String,dynamic>{};
    String? error;
    if(_generate){
      if(!validGenerationRange(_date,_to,_today)){error='Choose 1–90 calendar days, starting today or later.';}
      payload.addAll({'from_date':_iso(_date),'to_date':_iso(_to)});
    }else{
      if(_reasonRequired){
        final reason=_reason.text.trim();
        if(reason.isEmpty||reason.runes.length>500){error='Enter a reason of 1–500 characters.';}
        payload.addAll({'session_id':widget.session!.id,'reason':reason});
      }
      if(!_cancel){
        final start=tz.TZDateTime(widget.zone,_date.year,_date.month,_date.day,_start.hour,_start.minute);
        final end=tz.TZDateTime(widget.zone,_date.year,_date.month,_date.day,_end.hour,_end.minute);
        if(!start.isAfter(DateTime.now())||!end.isAfter(start)||start.hour!=_start.hour||start.minute!=_start.minute||end.hour!=_end.hour||end.minute!=_end.minute||start.day!=_date.day||end.day!=_date.day){
          error='Choose valid future times on the same day, with end after start.';
        }
        if(_venue.text.trim().isEmpty||_venue.text.trim().runes.length>200){error='Enter a venue of 1–200 characters.';}
        payload.addAll({'starts_at':start.toUtc().toIso8601String(),'ends_at':end.toUtc().toIso8601String(),'venue_name':_venue.text.trim()});
      }
    }
    if(error!=null){setState(()=>_error=error);return;}
    Navigator.pop(context,payload);
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text({'CREATE_SESSION':'Create session','GENERATE_SESSIONS':'Generate sessions','CANCEL_SESSION':'Cancel session','RESCHEDULE_SESSION':'Reschedule session'}[widget.operation]!),
    content:SizedBox(width:420,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      if(widget.session!=null) Text('Original: ${DateFormat('yyyy-MM-dd HH:mm').format(tz.TZDateTime.from(widget.session!.start,widget.zone))} · ${widget.session!.venue}'),
      if(!_cancel) ListTile(title:Text(_generate?'From date (inclusive)':'Session date'),subtitle:Text(_iso(_date)),onTap:()=>_pickDate(false)),
      if(_generate) ...[
        ListTile(title:const Text('To date (exclusive)'),subtitle:Text(_iso(_to)),onTap:()=>_pickDate(true)),
        const Text('Up to 90 days and 200 occurrences. Existing occurrences are skipped; a conflict aborts the entire request.'),
      ]else if(!_cancel) ...[
        ListTile(title:const Text('Start time'),subtitle:Text(_start.format(context)),onTap:()=>_pickTime(false)),
        ListTile(title:const Text('End time'),subtitle:Text(_end.format(context)),onTap:()=>_pickTime(true)),
        TextField(controller:_venue,decoration:const InputDecoration(labelText:'Venue')),
      ],
      if(_reasonRequired) TextField(controller:_reason,decoration:const InputDecoration(labelText:'Reason'),maxLength:500),
      if(_cancel) const Text('Cancellation preserves the original session and its history.'),
      if(_error!=null) Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Back')),
      FilledButton(onPressed:_save,child:Text(_cancel?'Confirm cancellation':_generate?'Generate':'Save session'))],
  );
}
