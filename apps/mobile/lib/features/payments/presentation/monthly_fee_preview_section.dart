import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../../classes/data/class_repository.dart';
import '../data/monthly_fee_repository.dart';

class MonthlyFeePreviewSection extends StatefulWidget{
  const MonthlyFeePreviewSection({super.key,required this.source,required this.classes,
    required this.instituteId,required this.studentId,required this.timezone});
  final MonthlyFeeSource source;
  final ClassSource classes;
  final String instituteId,studentId,timezone;
  @override
  State<MonthlyFeePreviewSection> createState()=>_MonthlyFeePreviewSectionState();
}
class _MonthlyFeePreviewSectionState extends State<MonthlyFeePreviewSection>{
  late Future<List<ClassRecord>> _classes;
  String? _classId;
  late String _month;
  MonthlyPreview? _preview;
  String _message='';
  bool _loading=false;
  int _generation=0;
  String get _today=>billingMonth(tz.TZDateTime.now(tz.getLocation(widget.timezone)));
  @override
  void initState(){
    super.initState();tzdata.initializeTimeZones();
    _month=_today;_classes=widget.classes.load(widget.instituteId);
  }
  @override
  void didUpdateWidget(covariant MonthlyFeePreviewSection old){
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.studentId!=widget.studentId||
      old.classes!=widget.classes||old.source!=widget.source){
      _generation++;_classId=null;_preview=null;_message='';_loading=false;
      _month=_today;_classes=widget.classes.load(widget.instituteId);
    }
  }
  @override
  void dispose(){_generation++;super.dispose();}
  Future<void> _chooseMonth()async{
    final value=await showDatePicker(context:context,initialDate:DateTime.parse(_month),
      firstDate:DateTime(2000),lastDate:DateTime(2099,12,31),
      initialDatePickerMode:DatePickerMode.year);
    if(!mounted||value==null){return;}
    _generation++;
    setState((){_month=billingMonth(value);_preview=null;_message='';_loading=false;});
  }
  Future<void> _run()async{
    if(_loading||_classId==null){return;}
    final generation=++_generation;
    setState((){_loading=true;_preview=null;_message='';});
    try{
      final value=await widget.source.preview(widget.instituteId,_classId!,
        widget.studentId,_month);
      if(!mounted||generation!=_generation){return;}
      setState(()=>_preview=value);
    }catch(e){
      if(mounted&&generation==_generation){
        setState(()=>_message=monthlyFeeError(e));
      }
    }finally{
      if(mounted&&generation==_generation){setState(()=>_loading=false);}
    }
  }
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Divider(),
    Text('Monthly fee preview',style:Theme.of(context).textTheme.titleLarge),
    const Text('Estimate only — does not create an obligation, balance, payment or receipt. '
      'Verify the full monthly session calendar before relying on scheduled-day counts.'),
    FutureBuilder<List<ClassRecord>>(future:_classes,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done){
        return const Center(child:CircularProgressIndicator());
      }
      if(snapshot.hasError||!snapshot.hasData){
        return Column(children:[const Text('Unable to load classes for fee preview.'),
          TextButton(onPressed:()=>setState(()=>
            _classes=widget.classes.load(widget.instituteId)),child:const Text('Retry classes'))]);
      }
      return InputDecorator(decoration:const InputDecoration(labelText:'Class'),
        child:DropdownButtonHideUnderline(child:DropdownButton<String>(
          value:_classId,isExpanded:true,hint:const Text('Select class'),
          items:[for(final c in snapshot.data!)
            DropdownMenuItem(value:c.id,child:Text('${c.details.code} · ${c.details.name}',
              overflow:TextOverflow.ellipsis))],
          onChanged:(value){_generation++;setState((){_classId=value;_preview=null;_message='';_loading=false;});}
        )));
    }),
    OutlinedButton(onPressed:_chooseMonth,child:Text('Preview month: $_month')),
    FilledButton(onPressed:_loading||_classId==null?null:_run,
      child:const Text('Calculate preview')),
    if(_loading)const LinearProgressIndicator(),
    if(_message.isNotEmpty)Text(_message),
    if(_preview case final preview?)Card(child:Column(children:[
      ListTile(title:Text('Status: ${preview.status} · Not binding'),
        subtitle:Text('Scheduled days: ${preview.scheduled} · '
          'Covered days: ${preview.eligible}\n'
          'Policy: ${preview.policy.source} · '
          'Threshold ${preview.policy.threshold}% · Reduced ${preview.policy.reduced}%')),
      ListTile(title:Text(preview.amount==null?'Amount unavailable (not zero)':
        'LKR ${preview.amount!.toStringAsFixed(2)}'),
        subtitle:Text('Rate: ${preview.rate==null?'Not determined':'${preview.rate}%'}'
          '\nDue: ${preview.due??'Not calculated'}')),
      if(preview.status=='NO_SCHEDULE')
        const Text('No scheduled session dates: this does not mean tuition is free.'),
    ])),
  ]);
}
