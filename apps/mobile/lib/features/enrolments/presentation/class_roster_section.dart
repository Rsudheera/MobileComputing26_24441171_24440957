import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/class_roster_repository.dart';
import '../data/enrolment_repository.dart';

class ClassRosterSection extends StatefulWidget {
  const ClassRosterSection({super.key,required this.source,
    required this.instituteId,required this.classId,required this.timezone});
  final ClassRosterSource source;
  final String instituteId,classId,timezone;

  @override
  State<ClassRosterSection> createState()=>_ClassRosterSectionState();
}
class _ClassRosterSectionState extends State<ClassRosterSection>{
  final _search=TextEditingController();
  late Future<ClassRosterPage> _future;
  final _rows=<RosterStudent>[];
  late String _asOf;
  String _appliedSearch='',_message='';
  String? _nextCode;
  bool _hasMore=false,_loadingMore=false;
  int _request=0;

  String get _today=>dateOnly(tz.TZDateTime.now(tz.getLocation(widget.timezone)));

  @override
  void initState(){
    super.initState();
    tzdata.initializeTimeZones();
    _asOf=_today;
    _refresh();
  }

  void _refresh(){
    final request=++_request;
    _rows.clear();
    _nextCode=null;
    _hasMore=false;
    _loadingMore=false;
    _message='';
    _future=widget.source.load(widget.instituteId,widget.classId,
      asOf:_asOf,search:_appliedSearch).then((page){
      if(!mounted||request!=_request){throw StateError('Stale roster request');}
      _rows.addAll(page.items);
      _hasMore=page.hasMore;
      _nextCode=page.nextCode;
      return page;
    });
    if(mounted){setState((){});}
  }

  @override
  void didUpdateWidget(covariant ClassRosterSection old){
    super.didUpdateWidget(old);
    if(widget.instituteId!=old.instituteId||widget.classId!=old.classId||
        widget.source!=old.source||widget.timezone!=old.timezone){
      _asOf=_today;
      _search.clear();
      _appliedSearch='';
      _refresh();
    }
  }

  @override
  void dispose(){
    _request++;
    _search.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final value=await showDatePicker(context:context,
      initialDate:DateTime.parse(_asOf),
      firstDate:DateTime(2000),lastDate:DateTime(2100));
    if(!mounted||value==null){return;}
    _asOf=dateOnly(value);
    _refresh();
  }

  Future<void> _more() async {
    if(_loadingMore||!_hasMore||_nextCode==null){return;}
    final request=_request;
    final cursor=_nextCode;
    setState(()=>_loadingMore=true);
    try{
      final page=await widget.source.load(widget.instituteId,widget.classId,
        asOf:_asOf,search:_appliedSearch,afterCode:cursor);
      if(!mounted||request!=_request){return;}
      setState((){
        _rows.addAll(page.items);
        _hasMore=page.hasMore;
        _nextCode=page.nextCode;
        _message='';
      });
    }catch(_){
      if(mounted&&request==_request){
        setState(()=>_message='Unable to load more roster entries. Retry.');
      }
    }finally{
      if(mounted&&request==_request){setState(()=>_loadingMore=false);}
    }
  }

  @override
  Widget build(BuildContext context)=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Divider(),
      Row(children:[
        Expanded(child:Text('Class roster',style:Theme.of(context).textTheme.titleLarge)),
        IconButton(tooltip:'Refresh class roster',onPressed:_refresh,
          icon:const Icon(Icons.refresh)),
      ]),
      const Text('Students with enrolment coverage on the selected date. '
        'Not an attendance register or payment eligibility list.'),
      OutlinedButton(onPressed:_chooseDate,child:Text('Roster as of $_asOf')),
      TextField(controller:_search,onSubmitted:(_){
        _appliedSearch=_search.text.trim();
        _refresh();
      },decoration:InputDecoration(labelText:'Search roster by student code or name',
        suffixIcon:IconButton(tooltip:'Search roster',icon:const Icon(Icons.search),
          onPressed:(){
            _appliedSearch=_search.text.trim();
            _refresh();
          }))),
      if(_message.isNotEmpty)Text(_message),
      FutureBuilder<ClassRosterPage>(future:_future,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done){
          return const Center(child:CircularProgressIndicator());
        }
        if(snapshot.hasError||!snapshot.hasData){
          return Column(children:[
            Text(rosterError(snapshot.error??StateError('Roster request failed'))),
            TextButton(onPressed:_refresh,child:const Text('Retry roster')),
          ]);
        }
        final page=snapshot.requireData;
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('Showing coverage on ${page.asOf} · ${page.classCode}'
            '${page.archived?' · Archived class':''}'),
          if(_rows.isEmpty)const Text('No enrolled students match this date and search.'),
          for(final student in _rows)
            Card(child:ListTile(
              title:Text('${student.studentCode} · ${student.name}'),
              subtitle:Text('Status: ${student.status}'
                '${student.studentActive?'':' · Archived student'}\n'
                'From ${student.start} · To (exclusive): ${student.end??'Open-ended'}'))),
          if(_hasMore)
            TextButton(onPressed:_loadingMore?null:_more,
              child:Text(_loadingMore?'Loading…':'Load more students')),
        ]);
      }),
    ]);
}
